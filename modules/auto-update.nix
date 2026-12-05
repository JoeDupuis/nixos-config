{ config, lib, pkgs, ... }:
let
  cfg = config.services.autoUpdate;
  stateDir = "/var/lib/auto-update";

  update = pkgs.writeShellApplication {
    name = "auto-update";
    runtimeInputs = with pkgs; [ coreutils gnugrep gawk curl jq systemd config.nix.package.out config.system.build.nixos-rebuild ]
      ++ lib.optional config.virtualisation.docker.enable config.virtualisation.docker.package
      ++ lib.optional config.virtualisation.incus.enable config.virtualisation.incus.package;
    text = ''
      state=${stateDir}
      channels=/nix/var/nix/profiles/per-user/root/channels

      record() {
        printf '%s\n%s\n' "$1" "$2" > "$state/last.tmp"
        mv -f "$state/last.tmp" "$state/last"
        echo "$1: $2"
      }

      snapshot() {
        systemctl list-units --state=failed --no-legend --plain | awk '{print "unit " $1}' \
          | grep -vE '^unit (auto-update|health-(collect|report))\.service$' || true
        ${lib.optionalString config.virtualisation.docker.enable ''
        docker ps --format 'docker {{.Names}}' 2>/dev/null | sed -E 's/-[0-9a-f]{12}$//' | sort -u || true
        ''}
        ${lib.optionalString config.virtualisation.incus.enable ''
        incus list --format csv --columns ns 2>/dev/null | awk -F, '$2 == "RUNNING" {print "incus " $1}' || true
        ''}
        ${lib.optionalString (cfg.gatusUrl != null && cfg.gatusGroups != [ ]) ''
        curl -fsS -m 20 "${cfg.gatusUrl}/api/v1/endpoints/statuses?page=1&pageSize=1" 2>/dev/null \
          | jq -r --argjson groups '${builtins.toJSON cfg.gatusGroups}' --argjson skip '${builtins.toJSON cfg.ignoreChecks}' \
            '.[] | select(.group as $g | $groups | index($g)) | select(.name as $n | $skip | index($n) | not)
                 | select(.results[-1].success) | "gatus " + .key' || true
        ''}
      }

      restore() {
        nix-channel --rollback >/dev/null || true
        nixos-rebuild switch --rollback || true
      }

      mkdir -p "$state"
      before_channel=$(readlink -f "$channels" || true)
      if ! nix-channel --update; then
        record failed "could not download the channel update"
        exit 1
      fi
      if [ "$(readlink -f "$channels")" = "$before_channel" ]; then
        record ok "already up to date ($(nixos-version))"
        exit 0
      fi

      sort -u <(snapshot) > "$state/before"

      if ! nixos-rebuild switch; then
        restore
        record rolled-back "the updated system failed to build or start"
        exit 1
      fi

      sleep ${toString (cfg.settleMinutes * 60)}
      ${lib.optionalString (config.services.healthReport.enable or false) "systemctl start health-report.service || true"}
      sleep 60
      sort -u <(snapshot) > "$state/after"

      lost=$(comm -23 "$state/before" "$state/after" | grep -v '^unit ' | awk '{print $2}' | paste -sd ' ' || true)
      new_failed=$(comm -13 "$state/before" "$state/after" | awk '$1 == "unit" {print $2}' | paste -sd ' ' || true)
      if [ -n "$lost$new_failed" ]; then
        restore
        record rolled-back "after the update:''${new_failed:+ failed $new_failed}''${lost:+ stopped or red $lost}"
        exit 1
      fi

      record ok "updated to $(nixos-version)"
    '';
  };
in
{
  options.services.autoUpdate = {
    enable = lib.mkEnableOption "weekly channel update with a health gate and rollback";
    onCalendar = lib.mkOption {
      type = lib.types.str;
      description = "When to update (systemd OnCalendar).";
    };
    randomizedDelay = lib.mkOption {
      type = lib.types.str;
      default = "0";
    };
    settleMinutes = lib.mkOption {
      type = lib.types.int;
      default = 8;
    };
    gatusUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = if config.services.healthReport.enable or false then config.services.healthReport.gatusUrl else null;
    };
    gatusGroups = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Gatus groups that must not go from green to red after the update.";
    };
    ignoreChecks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ (import ./monitoring/fleet.nix).labels.updates ];
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.auto-update = {
      description = "Update NixOS from its channel, roll back if anything breaks";
      restartIfChanged = false;
      unitConfig.X-StopOnRemoval = false;
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = config.nix.envVars // {
        inherit (config.environment.sessionVariables) NIX_PATH;
        HOME = "/root";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe update;
        StateDirectory = "auto-update";
        TimeoutStartSec = "3h";
      };
    };

    systemd.timers.auto-update = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        RandomizedDelaySec = cfg.randomizedDelay;
        FixedRandomDelay = true;
        Persistent = true;
      };
    };
  };
}
