{ config, lib, pkgs, ... }:
let
  watchdog = pkgs.writers.writePython3Bin "media-watchdog" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./media-watchdog.py);
  statusFile = "/run/media-watchdog/status";
in
{
  services.healthReport.extraChecks.downloads = statusFile;

  systemd.services.media-watchdog = {
    description = "Swap stuck Sonarr/Radarr torrents for a seeded release";
    after = [ "sonarr.service" "radarr.service" "qbittorrent.service" ];
    environment.STATUS_FILE = statusFile;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe watchdog;
      User = "media-watchdog";
      Group = "media-watchdog";
      LoadCredential = [
        "sonarr:/var/lib/sonarr/.config/NzbDrone/config.xml"
        "radarr:/var/lib/radarr/.config/Radarr/config.xml"
      ];
      StateDirectory = "media-watchdog";
      RuntimeDirectory = "media-watchdog";
      RuntimeDirectoryMode = "0755";
      RuntimeDirectoryPreserve = true;
      IPAddressAllow = "localhost";
      IPAddressDeny = "any";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      CapabilityBoundingSet = "";
      SystemCallFilter = [ "@system-service" ];
    };
  };

  users.users.media-watchdog = {
    isSystemUser = true;
    group = "media-watchdog";
  };
  users.groups.media-watchdog = { };

  systemd.timers.media-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "10m";
      OnUnitActiveSec = "10m";
    };
  };
}
