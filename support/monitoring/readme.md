# Monitoring

- **Gatus** on tinkles (`http://tinkles:8095`, tailnet only): checks the public sites and the media apps over HTTP, and receives results pushed by each host. Red results go to the ntfy topic as a phone push; nothing else notifies.
- **Health report** on every host (`modules/monitoring/agent.nix`): every 5 minutes a root collector with no network checks disk fill (90%), SMART, failed systemd units, incus containers and backup age, then an unprivileged pusher sends the results to Gatus with a per-host token. Gatus holds no keys or access to any host. If a host stops reporting for 20 minutes, its checks go red.
- **Backups**: a backup unit listed in `services.healthReport.backups` touches `/var/lib/backup-status/<name>` when it succeeds; red if older than 26h.
- **Beszel** hub on tinkles (`http://tinkles:8090`, tailnet only) with agents on each host: CPU, memory, disk and network history. Agents connect out to the hub; they listen on localhost only and get no docker or journal access.
- **Outside heartbeat**: tinkles pings a Healthchecks.io URL every 5 minutes while Gatus is healthy. If the house, tinkles or Gatus goes down, Healthchecks.io notifies ntfy.

Hosts and their pushed checks are listed in `modules/monitoring/fleet.nix`; the build fails if a host's checks drift from that list.

## First deploy

1. From the Mac: `support/monitoring/setup-secrets.sh` (asks for the ntfy topic and your sudo password on each host).
2. On tinkles, then birdperson: `cd /etc/nixos && git pull && sudo nixos-rebuild switch`.
3. Open `http://tinkles:8090`, create the admin account, then **Add system** for tinkles and birdperson. Put the `KEY` and `TOKEN` it shows into `/var/lib/secrets/beszel-agent.env` on each host (mode 600) and run `sudo systemctl start beszel-agent`.
4. Healthchecks.io: create a check (period 5 min, grace 10 min), add the ntfy integration with the same topic, and save its ping URL to `/var/lib/secrets/healthchecks-ping-url` on tinkles (mode 600).

## Adding a host

Import `modules/monitoring/agent.nix`, add the host and its checks to `fleet.nix`, rerun the secrets script with the host in `agents`, and add it in Beszel.

## Media watchdog (plex)

`modules/monitoring/media-watchdog.nix` runs every 10 minutes on plex with only localhost network access and the Sonarr/Radarr API keys. A torrent counts as stuck when it has had no metadata for 2h, no progress for 6h, sat queued for 24h, or failed. The watchdog then removes it with its data, blocklists the release, and grabs the first alternative with 5+ seeders, or starts a new search if there is none. It swaps at most 3 per run and 3 per title per week. After that, and for imports that need a human, the `plex / downloads` check in Gatus goes red. Logs: `journalctl -u media-watchdog`.

## Status page

`http://tinkles/` (tailnet only) shows five areas (Uptime, Backups, Media, Updates, Security) as green, amber or red, with the reason and the next step for anything that isn't green. `modules/monitoring/status-page.py` reads Gatus every 2 minutes and writes `/var/lib/status-page/status.json`; nginx serves it with a static page. Amber means a check recovered in the last 24 hours, packages are over 30 days old, or a known risk is open.

Known risks that no check can see (audit findings) live in `/var/lib/status-page/risks.json` on tinkles, not in this public repo: a list of `{ "title", "where", "area" (default security), "severity": "high" | "medium", "why", "next", "since", "done" }`. Set `done: true` or remove an entry once fixed.

Every Monday at 9:00 the same script sends one quiet ntfy push with each area's color and what needs a look, linking to the page.

Each host also reports two checks for the page: `updates` (NixOS release still supported, root channel updated in the last 30 days; never pushes an alert) and `tailscale-key` (Tailscale login valid for 14 more days).

## Automatic updates

`modules/auto-update.nix` updates each machine from its NixOS channel once a week, one machine per night: plex Tuesday 04:00, birdperson Wednesday 04:00, the tinkles containers Thursday from 02:00, 25 minutes apart in the order of `containerUpdateOrder` in `fleet.nix`, tinkles Friday 04:00. It runs `nix-channel --update` and `nixos-rebuild switch`, waits 8 minutes, then compares with before: a systemd unit that newly failed, a docker or incus container that stopped, or a Gatus check in the machine's groups that went from green to red rolls the channel and the system back. The result is in `/var/lib/auto-update/last` and shows on the status page's Updates tile. It never moves to a new NixOS release; that stays a reviewed PR. It does not reboot, so new kernels wait for the next reboot.
