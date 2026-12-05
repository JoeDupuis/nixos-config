{ config, lib, pkgs, ... }:
let
  settings = import ./settings.nix;
  server = settings.server;
  secrets = "/var/lib/secrets";

  prune = pkgs.writeShellApplication {
    name = "restic-prune";
    runtimeInputs = [ pkgs.restic ];
    text = ''
      failed=""
      for client in ${lib.concatStringsSep " " settings.clients}; do
        repo=${server.dataDir}/$client
        password=$CREDENTIALS_DIRECTORY/$client
        if [ ! -e "$repo/config" ]; then
          echo "$client: no repository yet, skipping"
          continue
        fi
        echo "== $client"
        if ! restic -r "$repo" --password-file "$password" forget --group-by host,tags ${lib.escapeShellArgs settings.retention} --prune \
          || ! restic -r "$repo" --password-file "$password" check --read-data-subset=2%; then
          failed="$failed $client"
        fi
      done
      if [ -n "$failed" ]; then
        echo "failed:$failed" >&2
        exit 1
      fi
    '';
  };
in
{
  fileSystems.${server.dataDir} = {
    device = server.storage;
    fsType = "none";
    options = [ "bind" "nofail" "x-systemd.requires-mounts-for=${dirOf server.storage}" ];
  };

  services.restic.server = {
    enable = true;
    listenAddress = toString server.port;
    dataDir = server.dataDir;
    appendOnly = true;
    privateRepos = true;
    htpasswd-file = "${secrets}/restic-htpasswd";
  };

  systemd.sockets.restic-rest-server.unitConfig.ConditionPathExists = "${secrets}/restic-htpasswd";
  systemd.services.restic-rest-server.unitConfig.RequiresMountsFor = [ server.dataDir ];

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ server.port ];

  systemd.services.restic-prune = {
    description = "Apply retention to the restic repositories and spot-check their data";
    after = [ "local-fs.target" ];
    unitConfig = {
      RequiresMountsFor = [ server.dataDir ];
      ConditionPathExists = map (client: "${secrets}/restic-${client}-password") settings.clients;
    };
    environment.RESTIC_CACHE_DIR = "/var/cache/restic-prune";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe prune;
      User = "restic";
      Group = "restic";
      LoadCredential = map (client: "${client}:${secrets}/restic-${client}-password") settings.clients;
      CacheDirectory = "restic-prune";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.timers.restic-prune = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 06:00";
      Persistent = true;
    };
  };
}
