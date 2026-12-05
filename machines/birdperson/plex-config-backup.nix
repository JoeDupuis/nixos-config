{ pkgs, ... }:
let
  rootfs = "/mnt/storage/incus/containers/plex/rootfs";
  plex = "${rootfs}/var/lib/plex/Plex Media Server";
  stage = "/var/lib/plex-config-backup";
in
{
  systemd.tmpfiles.rules = [ "d ${stage} 0700 root root -" ];

  services.borgbackup.jobs.plex-config = {
    repo = "/home/twistedjoe/archives/borg_plex_config";
    encryption.mode = "none";
    compression = "auto,zstd";
    doInit = true;
    startAt = "*-*-* 04:30:00";
    persistentTimer = true;
    readWritePaths = [ stage ];
    preHook = ''
      ${pkgs.sqlite}/bin/sqlite3 ${rootfs}/var/lib/private/seerr/db/db.sqlite3 ".timeout 30000" ".backup '${stage}/seerr.sqlite3'"
      chmod 0600 ${stage}/seerr.sqlite3
    '';
    paths = [
      stage
      "${plex}/Preferences.xml"
      "${plex}/Plug-in Support/Databases"
      "${rootfs}/var/lib/sonarr/.config/NzbDrone/Backups"
      "${rootfs}/var/lib/radarr/.config/Radarr/Backups"
      "${rootfs}/var/lib/prowlarr/Backups"
      "${rootfs}/var/lib/bazarr/backup"
      "${rootfs}/var/lib/private/seerr/settings.json"
    ];
    exclude = [
      "*/Databases/*.db"
      "*/Databases/*.db-wal"
      "*/Databases/*.db-shm"
    ];
    prune.keep = {
      daily = 7;
      weekly = 4;
      monthly = 6;
    };
  };

  services.healthReport.backups.plex-config.unit = "borgbackup-job-plex-config";
}
