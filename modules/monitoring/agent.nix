{ config, lib, pkgs, ... }:
let
  fleet = import ./fleet.nix;
  pinned = (import ./pinned.nix).pkgs pkgs.stdenv.hostPlatform.system;
in
{
  imports = [ ./health-report.nix ];

  services.healthReport.enable = true;

  services.beszel.agent = {
    enable = true;
    package = pinned.beszel;
    environmentFile = "/var/lib/secrets/beszel-agent.env";
    environment = {
      HUB_URL = "http://${fleet.server.tailnetAddress}:${toString fleet.server.beszelPort}";
      LISTEN = "127.0.0.1:45876";
      SKIP_SYSTEMD_LOGS = true;
    };
  };

  systemd.services.beszel-agent = {
    unitConfig.ConditionPathExists = "/var/lib/secrets/beszel-agent.env";
    serviceConfig.SupplementaryGroups = lib.mkForce [ ];
  };
}
