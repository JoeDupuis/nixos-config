import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HOUR = 3600
STALL_SECONDS = int(os.environ.get("STALL_HOURS", "6")) * HOUR
METADATA_SECONDS = int(os.environ.get("METADATA_HOURS", "2")) * HOUR
QUEUED_SECONDS = int(os.environ.get("QUEUED_HOURS", "24")) * HOUR
MIN_SEEDERS = int(os.environ.get("MIN_SEEDERS", "5"))
MAX_SWAPS_PER_RUN = int(os.environ.get("MAX_SWAPS_PER_RUN", "3"))
MAX_SWAPS_PER_ITEM = int(os.environ.get("MAX_SWAPS_PER_ITEM", "3"))
SWAP_WINDOW = 7 * 24 * HOUR
DRY_RUN = os.environ.get("DRY_RUN") == "1"
STATE_FILE = os.path.join(os.environ.get("STATE_DIRECTORY", "."), "state.json")
STATUS_FILE = os.environ.get("STATUS_FILE", "status")
CREDENTIALS = os.environ.get("CREDENTIALS_DIRECTORY", ".")

ARRS = {
    "sonarr": {"port": 8989, "item": "episode", "search": "EpisodeSearch"},
    "radarr": {"port": 7878, "item": "movie", "search": "MoviesSearch"},
}


def log(message):
    print(message, flush=True)


class Arr:
    def __init__(self, name):
        self.name = name
        self.conf = ARRS[name]
        with open(os.path.join(CREDENTIALS, name)) as config:
            match = re.search(r"<ApiKey>([^<]+)</ApiKey>", config.read())
        if not match:
            raise RuntimeError(f"{name}: no ApiKey in config.xml")
        self.key = match.group(1)

    def call(self, method, path, body=None, timeout=30):
        url = f"http://127.0.0.1:{self.conf['port']}/api/v3/{path}"
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("X-Api-Key", self.key)
        request.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(request, timeout=timeout) as response:
            raw = response.read()
        return json.loads(raw) if raw else None

    def queue(self):
        query = "queue?pageSize=500&includeEpisode=true&includeMovie=true"
        return self.call("GET", query)["records"]

    def item_id(self, record):
        return record.get(f"{self.conf['item']}Id")

    def remove_and_blocklist(self, record):
        query = urllib.parse.urlencode({
            "removeFromClient": "true",
            "blocklist": "true",
            "skipRedownload": "true",
        })
        self.call("DELETE", f"queue/{record['id']}?{query}")

    def pick_release(self, item_id):
        releases = self.call(
            "GET", f"release?{self.conf['item']}Id={item_id}", timeout=180
        )
        for release in releases or []:
            if release.get("protocol") != "torrent":
                continue
            if (release.get("seeders") or 0) < MIN_SEEDERS:
                continue
            rejections = release.get("rejections") or []
            if all("queue" in str(r).lower() for r in rejections):
                return release
        return None

    def grab(self, release):
        self.call(
            "POST",
            "release",
            {"guid": release["guid"], "indexerId": release["indexerId"]},
            timeout=60,
        )

    def search(self, item_id):
        key = "episodeIds" if self.conf["item"] == "episode" else "movieIds"
        self.call("POST", "command", {"name": self.conf["search"], key: [item_id]})


def load_state():
    try:
        with open(STATE_FILE) as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return {"downloads": {}, "swaps": {}}


def save_state(state):
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f)
    os.replace(tmp, STATE_FILE)


def write_status(ok, message):
    tmp = STATUS_FILE + ".tmp"
    with open(tmp, "w") as f:
        f.write(("ok" if ok else "fail") + "\n" + message[:900] + "\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, STATUS_FILE)


def stuck_reason(record, seen, now):
    status = (record.get("status") or "").lower()
    error = (record.get("errorMessage") or "").lower()
    idle = now - seen["since"]
    if status == "failed":
        return "download failed"
    if "metadata" in error:
        if idle >= METADATA_SECONDS:
            return f"no metadata for {idle // HOUR}h"
        return None
    if status == "queued":
        if idle >= QUEUED_SECONDS:
            return f"queued for {idle // HOUR}h"
        return None
    if status in ("downloading", "warning", "stalled"):
        if idle >= STALL_SECONDS:
            return f"no progress for {idle // HOUR}h"
    return None


def needs_human(record):
    state = record.get("trackedDownloadState") or ""
    if state in ("importBlocked", "failedPending"):
        messages = [
            m
            for s in record.get("statusMessages") or []
            for m in s.get("messages") or []
        ]
        return messages[0] if messages else state
    return None


def track(record, downloads, now):
    download_id = record.get("downloadId") or f"queue-{record['id']}"
    left = record.get("sizeleft")
    status = record.get("status")
    previous = downloads.get(download_id)
    if previous is None or previous["sizeleft"] != left or previous["status"] != status:
        seen = {"sizeleft": left, "status": status, "since": now}
    else:
        seen = previous
    return download_id, seen


def swap(arr, record, reason, state, now):
    item_id = arr.item_id(record)
    item_key = f"{arr.name}:{item_id}"
    title = record.get("title") or item_key
    history = [t for t in state["swaps"].get(item_key, []) if now - t < SWAP_WINDOW]
    if len(history) >= MAX_SWAPS_PER_ITEM:
        state["swaps"][item_key] = history
        return f"{title}: {reason}, gave up after {len(history)} swaps this week"
    log(f"{arr.name}: swapping {title} ({reason})")
    if DRY_RUN:
        return None
    arr.remove_and_blocklist(record)
    history.append(now)
    state["swaps"][item_key] = history
    release = arr.pick_release(item_id) if item_id else None
    if release:
        arr.grab(release)
        log(f"{arr.name}: grabbed {release.get('title')} ({release.get('seeders')} seeders)")
    elif item_id:
        arr.search(item_id)
        log(f"{arr.name}: no release with {MIN_SEEDERS}+ seeders, asked for a new search")
    return None


def main():
    now = int(time.time())
    state = load_state()
    downloads = {}
    problems = []
    swapped = 0
    queued_total = 0

    for name in ARRS:
        try:
            arr = Arr(name)
            records = arr.queue()
        except (OSError, RuntimeError, urllib.error.URLError, ValueError) as e:
            problems.append(f"{name} unreachable: {e}")
            continue
        queued_total += len(records)
        for record in records:
            if record.get("protocol") != "torrent":
                continue
            download_id, seen = track(record, state["downloads"], now)
            downloads[download_id] = seen
            human = needs_human(record)
            if human:
                problems.append(f"{record.get('title')}: {human}")
                continue
            reason = stuck_reason(record, seen, now)
            if not reason:
                continue
            if swapped >= MAX_SWAPS_PER_RUN:
                continue
            try:
                problem = swap(arr, record, reason, state, now)
            except (OSError, urllib.error.URLError, ValueError) as e:
                problem = f"{record.get('title')}: swap failed: {e}"
            if problem:
                problems.append(problem)
            else:
                swapped += 1
                downloads.pop(download_id, None)

    state["downloads"] = downloads
    if not DRY_RUN:
        save_state(state)
        if problems:
            write_status(False, "; ".join(problems))
        else:
            write_status(True, f"{queued_total} in queue, {swapped} swapped this run")
    for problem in problems:
        log(f"problem: {problem}")
    log(f"done: {queued_total} in queue, {swapped} swapped, {len(problems)} problems")
    return 0


if __name__ == "__main__":
    sys.exit(main())
