{ config, lib, pkgs, ... }:
let
  fleet = import ./fleet.nix;
  server = fleet.server;
  stateDir = "/var/lib/status-page";
  pageUrl = "http://${server.host}/";

  catalog = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList
    (host: hostCfg: map (check: lib.nameValuePair (fleet.gatusKey host (fleet.label check)) {
      inherit host;
      app = host;
      area = fleet.area check;
      kind = if lib.hasPrefix "backup-" check then "backup" else check;
      title = fleet.label check;
    }) hostCfg.checks)
    fleet.hosts));

  catalogFile = pkgs.writeText "status-page-catalog.json" (builtins.toJSON catalog);

  builder = pkgs.writers.writePython3Bin "status-page" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./status-page.py);

  site = pkgs.runCommand "status-page-site" { } ''
    mkdir -p $out
    cp ${./status-page.html} $out/index.html
  '';

  unit = extraArgs: {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "gatus.service" ];
    environment = {
      GATUS_URL = "http://127.0.0.1:${toString server.gatusPort}";
      CATALOG = toString catalogFile;
      STATE_DIR = stateDir;
      PAGE_URL = pageUrl;
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe builder}${extraArgs}";
      User = "status-page";
      Group = "status-page";
      LoadCredential = "gatus-env:/var/lib/secrets/gatus.env";
      ReadWritePaths = [ stateDir ];
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
      CapabilityBoundingSet = "";
      SystemCallFilter = [ "@system-service" ];
    };
  };
in
{
  users.users.status-page = {
    isSystemUser = true;
    group = "status-page";
  };
  users.groups.status-page = { };

  systemd.tmpfiles.rules = [ "d ${stateDir} 0755 status-page status-page -" ];

  systemd.services.status-page = unit "" // {
    description = "Turn Gatus results into the at-a-glance status page";
    serviceConfig = (unit "").serviceConfig // {
      IPAddressAllow = "localhost";
      IPAddressDeny = "any";
    };
  };

  systemd.timers.status-page = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3m";
      OnUnitActiveSec = "2m";
    };
  };

  systemd.services.status-page-weekly = unit " --weekly" // {
    description = "Send the weekly infra summary to ntfy";
  };

  systemd.timers.status-page-weekly = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Mon *-*-* 09:00:00";
      Persistent = true;
    };
  };

  services.nginx = {
    enable = true;
    virtualHosts.status-page = {
      default = true;
      listen = [
        { addr = "0.0.0.0"; port = server.statusPagePort; }
        { addr = "[::]"; port = server.statusPagePort; }
      ];
      root = site;
      locations."= /status.json".extraConfig = ''
        alias ${stateDir}/status.json;
        add_header Cache-Control "no-store";
      '';
    };
  };

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ server.statusPagePort ];
}
