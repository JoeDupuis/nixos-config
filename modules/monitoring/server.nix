{ config, lib, pkgs, ... }:
let
  fleet = import ./fleet.nix;
  pinned = (import ./pinned.nix).pkgs pkgs.stdenv.hostPlatform.system;
  server = fleet.server;

  ntfy = {
    type = "custom";
    failure-threshold = 3;
    success-threshold = 2;
    send-on-resolved = true;
  };

  httpCheck = group: name: url: conditions: {
    inherit name group url conditions;
    interval = "2m";
    client.timeout = "15s";
    alerts = [ ntfy ];
  };

  publicSite = host: what: extra: httpCheck "public" "${host}: ${what}" "https://${host}"
    ([ "[CERTIFICATE_EXPIRATION] > 168h" ] ++ extra);

  pushed = host: check: {
    name = fleet.label check;
    group = host;
    token = "\${HEALTH_TOKEN_${lib.toUpper host}}";
    heartbeat.interval = "20m";
    alerts = lib.optional (!lib.elem check fleet.quiet) (ntfy // { failure-threshold = 2; success-threshold = 1; });
  };

  outsidePing = pkgs.writeShellApplication {
    name = "gatus-outside-ping";
    runtimeInputs = [ pkgs.curl ];
    text = ''
      curl -fsS -m 10 http://127.0.0.1:${toString server.gatusPort}/health >/dev/null
      curl -fsS -m 20 --retry 3 "$(cat "$CREDENTIALS_DIRECTORY/url")" >/dev/null
    '';
  };
in
{
  imports = [ ./beszel-compat.nix ./status-page.nix ];

  services.gatus = {
    enable = true;
    package = pinned.gatus;
    environmentFile = "/var/lib/secrets/gatus.env";
    settings = {
      web = {
        address = "0.0.0.0";
        port = server.gatusPort;
      };
      ui.title = "Joe's infra";
      storage = {
        type = "sqlite";
        path = "/var/lib/gatus/data.db";
      };
      alerting.custom = {
        url = "https://ntfy.sh/\${NTFY_TOPIC}";
        method = "POST";
        headers = {
          Title = "Infra alert";
          Priority = "4";
        };
        body = "[ALERT_TRIGGERED_OR_RESOLVED] [ENDPOINT_GROUP]: [ENDPOINT_NAME]\n[RESULT_ERRORS]";
        placeholders.ALERT_TRIGGERED_OR_RESOLVED = {
          TRIGGERED = "RED";
          RESOLVED = "Back to green";
        };
        overrides = map (group: {
          inherit group;
          body = "[ALERT_TRIGGERED_OR_RESOLVED] [ENDPOINT_NAME]\n[RESULT_CONDITIONS]\n[RESULT_ERRORS]";
        }) [ "public" "media" ];
      };
      endpoints = [
        (publicSite "dupuis.io" "redirects to joe.dupuis.io, TLS valid 7d+" [ "[STATUS] == 301" ] // { client = { timeout = "15s"; ignore-redirect = true; }; })
        (publicSite "joe.dupuis.io" "page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "filecrypt.dupuis.io" "login page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "rrc.dupuis.io" "login page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "pikle.dupuis.io" "login page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "human-ruby.dupuis.io" "page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "joffre.dupuis.io" "login page loads, TLS valid 7d+" [ "[STATUS] == 200" ])
        (publicSite "web-access.dupuis.io" "Cloudflare Access login answers, TLS valid 7d+" [ "[STATUS] == 401" ])
        (publicSite "discord-access.dupuis.io" "Cloudflare Access login answers, TLS valid 7d+" [ "[STATUS] == 401" ])
        (publicSite "hey.dupuis.io" "Cloudflare Access login answers, TLS valid 7d+" [ "[STATUS] == 401" ])
        (httpCheck "media" "Plex: server answers (/identity)" "https://plex.dupuis.io/identity" [ "[STATUS] == 200" ])
        (httpCheck "media" "Sonarr: app answers (/ping)" "https://sonarr.dupuis.io/ping" [ "[STATUS] == 200" "[BODY].status == OK" ])
        (httpCheck "media" "Radarr: app answers (/ping)" "https://radarr.dupuis.io/ping" [ "[STATUS] == 200" "[BODY].status == OK" ])
        (httpCheck "media" "Prowlarr: app answers (/ping)" "https://prowlarr.dupuis.io/ping" [ "[STATUS] == 200" "[BODY].status == OK" ])
        (httpCheck "media" "Overseerr: API status answers" "https://overseerr.dupuis.io/api/v1/status" [ "[STATUS] == 200" ])
        (httpCheck "media" "qBittorrent: web UI loads" "https://qbit.dupuis.io/" [ "[STATUS] == 200" ])
      ];
      external-endpoints = lib.concatLists (lib.mapAttrsToList
        (host: hostCfg: map (pushed host) hostCfg.checks)
        fleet.hosts);
    };
  };

  services.beszel.hub = {
    enable = true;
    package = pinned.beszel;
    host = "0.0.0.0";
    port = server.beszelPort;
  };

  networking.firewall.extraInputRules = ''
    ip saddr ${fleet.hosts.plex.lanAddress} tcp dport ${toString server.gatusPort} accept
  '';

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [
    server.gatusPort
    server.beszelPort
  ];

  systemd.services.gatus-outside-ping = {
    description = "Tell the outside heartbeat that this house and Gatus are alive";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "gatus.service" ];
    unitConfig.ConditionPathExists = "/var/lib/secrets/healthchecks-ping-url";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe outsidePing;
      DynamicUser = true;
      LoadCredential = "url:/var/lib/secrets/healthchecks-ping-url";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateDevices = true;
      CapabilityBoundingSet = "";
    };
  };

  systemd.services.health-report.after = [ "gatus.service" ];

  systemd.timers.gatus-outside-ping = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3m";
      OnUnitActiveSec = "5m";
    };
  };
}
