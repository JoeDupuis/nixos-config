import json
import os
import re
import sys
import tempfile
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone

GATUS_URL = os.environ["GATUS_URL"]
CATALOG = json.load(open(os.environ["CATALOG"]))
STATE_DIR = os.environ.get("STATE_DIR", "/var/lib/status-page")
PAGE_URL = os.environ["PAGE_URL"]

AREAS = [
    ("uptime", "Uptime", "Sites, machines and containers"),
    ("backups", "Backups", "Backups ran recently"),
    ("media", "Media", "Plex and the download apps"),
    ("updates", "Updates", "Software is supported and patched"),
    ("security", "Security", "Logins and known risks"),
]

RANK = {"green": 0, "amber": 1, "red": 2, "grey": 3}

NEXT_STEPS = {
    "public": "Ask Claude to check the {app} container on tinkles.",
    "media-app": "Ask Claude to restart {app} on the plex box.",
    "disk-space": "Free up space on {host}, or ask Claude what grew.",
    "failed-units": "Ask Claude to look at the crashed service on {host}.",
    "smart": "A disk on {host} is wearing out: make sure it is backed up and plan a replacement.",
    "incus": "Ask Claude to start the stopped container on {host}.",
    "backup": "Ask Claude to check the backup job on {host}.",
    "downloads": "Open the Sonarr or Radarr queue; the watchdog could not fix these.",
    "updates": "Ask Claude to look at the NixOS updates on {host}.",
    "container-updates": "Ask Claude to upgrade or set up auto-updates in those containers.",
    "tailscale-key": "Log {host} back in to Tailscale, or turn off key expiry for it in the admin console.",
    "heartbeat": "Check that {host} is powered on and online.",
    "risk": "{next}",
    "other": "Ask Claude to look at it.",
}


def now():
    return datetime.now(timezone.utc)


def parse_time(value):
    value = re.sub(r"(\.\d{6})\d+", r"\1", value).replace("Z", "+00:00")
    return datetime.fromisoformat(value)


def get_json(path):
    with urllib.request.urlopen(GATUS_URL + path, timeout=20) as response:
        return json.load(response)


def describe(entry, meta):
    kind = meta["kind"]
    errors = entry.get("errors") or []
    if any("heartbeat" in error for error in errors):
        return f"{meta['host']} stopped reporting", "heartbeat"
    for error in errors:
        if "timeout" in error.lower() or "deadline" in error.lower():
            return "no answer (timed out)", kind
        if "no such host" in error or "connection refused" in error:
            return "can't be reached", kind
    if errors:
        return errors[0][:200], kind
    for condition in entry.get("conditionResults") or []:
        if condition["success"]:
            continue
        text = condition["condition"]
        if "CERTIFICATE_EXPIRATION" in text:
            return "HTTPS certificate expires within 7 days", kind
        match = re.match(r"\[STATUS\] \((\d+)\)", text)
        if match:
            return f"answers with error {match.group(1)}", kind
        return text, kind
    return "check failed", kind


def severity(meta, ok, reason, recent_trouble):
    if ok:
        return "amber" if recent_trouble else "green"
    if meta["kind"] in ("updates", "container-updates") and "out of support" not in reason:
        return "amber"
    return "red"


def classify(endpoint):
    meta = CATALOG.get(endpoint["key"])
    if meta:
        return dict(meta)
    group, name = endpoint["group"], endpoint["name"]
    label = name.split(":")[0]
    if group == "public":
        return {"area": "uptime", "kind": "public", "host": "tinkles", "app": label, "title": label}
    if group == "media":
        return {"area": "media", "kind": "media-app", "host": "plex", "app": label, "title": label}
    return {"area": "uptime", "kind": "other", "host": group, "app": group, "title": name}


def load_risks():
    try:
        risks = json.load(open(os.path.join(STATE_DIR, "risks.json")))
    except FileNotFoundError:
        return []
    items = []
    for risk in risks:
        if risk.get("done"):
            continue
        items.append({
            "area": risk.get("area", "security"),
            "title": risk["title"],
            "host": risk.get("where", ""),
            "status": "red" if risk.get("severity") == "high" else "amber",
            "reason": risk.get("why", "known risk"),
            "next": risk.get("next", "Ask Claude about it."),
            "since": risk.get("since"),
        })
    return items


def build():
    generated = now()
    try:
        endpoints = get_json("/api/v1/endpoints/statuses?page=1&pageSize=1")
    except Exception as error:
        return {
            "generated_at": generated.isoformat(),
            "monitor_ok": False,
            "monitor_error": f"Can't reach Gatus on tinkles: {error}",
            "areas": [{"id": a, "title": t, "subtitle": s, "status": "grey", "items": [], "checks": 0, "week_incidents": 0} for a, t, s in AREAS],
        }

    items = []
    for endpoint in endpoints:
        if not endpoint.get("results"):
            continue
        meta = classify(endpoint)
        latest = endpoint["results"][-1]
        try:
            detail = get_json("/api/v1/endpoints/" + urllib.parse.quote(endpoint["key"], safe="") + "/statuses?page=1&pageSize=1")
            events = detail.get("events") or []
        except Exception:
            events = []
        problems = [parse_time(e["timestamp"]) for e in events if e["type"] == "UNHEALTHY"]
        recent_trouble = any(t > generated - timedelta(hours=24) for t in problems)
        week_incidents = sum(1 for t in problems if t > generated - timedelta(days=7))
        ok = latest["success"]
        reason, step_kind = ("", meta["kind"]) if ok else describe(latest, meta)
        if ok and recent_trouble:
            reason = "had a problem in the last 24h, fixed itself"
        status = severity(meta, ok, reason, recent_trouble)
        since = None
        if not ok:
            unhealthy = [e for e in events if e["type"] == "UNHEALTHY"]
            if unhealthy:
                since = unhealthy[-1]["timestamp"]
        items.append({
            "area": meta["area"],
            "title": meta.get("title", endpoint["name"]),
            "host": meta.get("host", ""),
            "status": status,
            "reason": reason,
            "next": NEXT_STEPS.get(step_kind, NEXT_STEPS["other"]).format(**meta) if status != "green" and not ok else "",
            "since": since,
            "week_incidents": week_incidents,
        })

    items.extend(load_risks())

    areas = []
    for area_id, title, subtitle in AREAS:
        mine = [i for i in items if i["area"] == area_id]
        mine.sort(key=lambda i: -RANK[i["status"]])
        status = mine[0]["status"] if mine else "green"
        areas.append({
            "id": area_id,
            "title": title,
            "subtitle": subtitle,
            "status": status,
            "checks": len(mine),
            "week_incidents": sum(i.get("week_incidents", 0) for i in mine),
            "items": mine,
        })

    return {"generated_at": generated.isoformat(), "monitor_ok": True, "areas": areas}


def write(status):
    path = os.path.join(STATE_DIR, "status.json")
    fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix=".status.")
    with os.fdopen(fd, "w") as out:
        json.dump(status, out, indent=1)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def ntfy_topic():
    for line in open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], "gatus-env")):
        if line.startswith("NTFY_TOPIC="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("NTFY_TOPIC missing from gatus.env")


def weekly(status):
    dots = {"green": "🟢", "amber": "🟠", "red": "🔴", "grey": "⚪"}
    lines = ["  ".join(f"{dots[a['status']]} {a['title']}" for a in status["areas"])]
    if not status["monitor_ok"]:
        lines.append(status["monitor_error"])
    for area in status["areas"]:
        for item in area["items"]:
            if item["status"] in ("red", "amber") and item["reason"] and "fixed itself" not in item["reason"]:
                lines.append(f"{area['title']}: {item['title']} on {item['host']}: {item['reason']}" if item["host"] else f"{area['title']}: {item['title']}")
    blips = sum(a["week_incidents"] for a in status["areas"])
    lines.append(f"This week: {blips} problem{'s' if blips != 1 else ''} detected" + (", all fixed" if blips and all(a["status"] in ("green", "amber") for a in status["areas"]) else ""))
    worst = max((a["status"] for a in status["areas"]), key=lambda s: RANK[s])
    request = urllib.request.Request(
        "https://ntfy.sh/" + ntfy_topic(),
        data="\n".join(lines[:8]).encode(),
        method="POST",
        headers={
            "Title": "Weekly infra check: all good" if worst == "green" else "Weekly infra check: needs a look",
            "Priority": "2" if worst == "green" else "3",
            "Click": PAGE_URL,
        },
    )
    urllib.request.urlopen(request, timeout=20).read()


def main():
    status = build()
    write(status)
    if len(sys.argv) > 1 and sys.argv[1] == "--weekly":
        weekly(status)


main()
