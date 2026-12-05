# Container backups

Every incus container on a client host is backed up nightly with restic to the
rest-server on the backup host (`modules/backup/settings.nix`). The server runs
in append-only mode, so a client can add snapshots but never delete them.
Retention and a data spot-check run weekly on the server (`restic-prune`).

Per container: its rootfs (minus docker image layers, caches and torrent
downloads), an online copy of every SQLite database, and its expanded incus
config. Per host: `/etc/nixos`, `/var/lib/secrets` and an incus database dump.
Containers listed one per line in `/var/lib/secrets/incus-backup-skip` are skipped.

## Add a client

On the backup host, as root: `support/backup/add-client.sh <client>`, then
write the two files it prints on the client (mode 0600). Keep a copy of every
repository password outside the house: without it the backups can't be read.

## Restore a container

    restic snapshots --tag <container>
    restic restore <snapshot> --target /tmp/restore
    incus create --empty <new-name> --storage <pool>
    rsync -aHAX /tmp/restore/<rootfs path>/ <pool source>/containers/<new-name>/rootfs/

SQLite copies taken during the backup are under the staging path in the same
snapshot (`sqlite/<path inside the container>`); prefer them over the live files.
Docker images are not backed up: redeploy the app (Kamal) after restoring.
