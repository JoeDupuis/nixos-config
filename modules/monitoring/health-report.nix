{ config, lib, pkgs, ... }:
let
  cfg = config.services.healthReport;
  fleet = import ./fleet.nix;
  hostName = config.networking.hostName;
  stateDir = "/run/health-report";
  backupDir = "/var/lib/backup-status";

  checkNames =
    [ "disk-space" "failed-units" ]
    ++ lib.optional cfg.smart "smart"
    ++ lib.optional cfg.incus.enable "incus"
    ++ map (name: "backup-${name}") (lib.attrNames cfg.backups)
    ++ lib.attrNames cfg.extraChecks;

  resultFile = check: cfg.extraChecks.${check} or "${stateDir}/${check}";

  backupLines = lib.concatStringsSep "\n" (lib.mapAttrsToList
    (name: backup: "check_backup ${lib.escapeShellArg name} ${toString backup.maxAgeHours}")
    cfg.backups);

  collect = pkgs.writeShellApplication {
    name = "health-collect";
    runtimeInputs = with pkgs; [ coreutils gawk gnugrep systemd smartmontools ]
      ++ lib.optional cfg.incus.enable config.virtualisation.incus.package;
    text = ''
      out=${stateDir}
      tmp=$(mktemp -d "$out/.collect.XXXXXX")
      trap 'rm -rf "$tmp"' EXIT

      report() {
        printf '%s\n%s\n' "$2" "$3" > "$tmp/$1"
      }

      check_disk() {
        local full
        full=$(df -P -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs -x ramfs -x fuse -x fuse.portal 2>/dev/null \
          | awk -v max=${toString cfg.diskThreshold} 'NR > 1 { use = $5; sub("%", "", use); if (use + 0 >= max) printf "%s %s%%, ", $6, use }' || true)
        if [ -n "$full" ]; then
          report disk-space fail "over ${toString cfg.diskThreshold}%: ''${full%, }"
        else
          report disk-space ok "all filesystems under ${toString cfg.diskThreshold}%"
        fi
      }

      check_failed_units() {
        local failed
        failed=$(systemctl list-units --state=failed --no-legend --plain | awk '{print $1}' \
          | grep -vE '^health-(collect|report)\.service$' | paste -sd ' ' || true)
        if [ -n "$failed" ]; then
          report failed-units fail "failed: $failed"
        else
          report failed-units ok "no failed units"
        fi
      }

      smart_problem() {
        local dev=$1 type=$2 output status
        set +e
        output=$(smartctl -H -A -d "$type" "$dev" 2>&1)
        status=$?
        set -e
        if [ $(( status & 3 )) -ne 0 ]; then
          echo "$dev unreadable"
          return
        fi
        if [ $(( status & 8 )) -ne 0 ]; then
          echo "$dev health check FAILED"
          return
        fi
        if [ $(( status & 16 )) -ne 0 ]; then
          echo "$dev prefail attribute below threshold"
          return
        fi
        awk -v dev="$dev" '
          $2 == "Current_Pending_Sector" && $10 + 0 > 0 { printf "%s %s pending sectors\n", dev, $10; exit }
          $2 == "Offline_Uncorrectable" && $10 + 0 > 0 { printf "%s %s uncorrectable sectors\n", dev, $10; exit }
          /^Critical Warning:/ && $3 != "0x00" { printf "%s NVMe critical warning %s\n", dev, $3; exit }
          /^Media and Data Integrity Errors:/ && $6 + 0 > 0 { printf "%s %s media errors\n", dev, $6; exit }
        ' <<< "$output"
      }

      check_smart() {
        local problems="" count=0 dev type problem
        while read -r dev _ type _; do
          [ -n "$dev" ] || continue
          count=$((count + 1))
          problem=$(smart_problem "$dev" "$type")
          if [ -n "$problem" ]; then
            problems="$problems$problem, "
          fi
        done < <(smartctl --scan)
        if [ "$count" -eq 0 ]; then
          report smart fail "no disks found by smartctl --scan"
        elif [ -n "$problems" ]; then
          report smart fail "''${problems%, }"
        else
          report smart ok "$count disks healthy"
        fi
      }

      check_incus() {
        local list down
        if ! list=$(incus list --format csv --columns ns 2>"$tmp/.incus-error"); then
          report incus fail "incus list failed: $(head -c 300 "$tmp/.incus-error")"
          return
        fi
        down=$(awk -F, -v ignore=" ${lib.concatStringsSep " " cfg.incus.ignore} " '$2 != "RUNNING" && index(ignore, " " $1 " ") == 0 { printf "%s(%s) ", $1, tolower($2) }' <<< "$list")
        if [ -n "$down" ]; then
          report incus fail "not running: ''${down% }"
        else
          report incus ok "all containers running"
        fi
      }

      check_backup() {
        local name=$1 max_hours=$2 marker age_hours
        marker=${backupDir}/$name
        if [ ! -e "$marker" ]; then
          report "backup-$name" fail "no successful run recorded yet"
          return
        fi
        age_hours=$(( ($(date +%s) - $(stat -c %Y "$marker")) / 3600 ))
        if [ "$age_hours" -ge "$max_hours" ]; then
          report "backup-$name" fail "last success ''${age_hours}h ago"
        else
          report "backup-$name" ok "last success ''${age_hours}h ago"
        fi
      }

      check_disk
      check_failed_units
      ${lib.optionalString cfg.smart "check_smart"}
      ${lib.optionalString cfg.incus.enable "check_incus"}
      ${backupLines}

      rm -f "$tmp/.incus-error"
      chmod 0644 "$tmp"/*
      mv -f "$tmp"/* "$out"/
    '';
  };

  push = pkgs.writeShellApplication {
    name = "health-report";
    runtimeInputs = with pkgs; [ coreutils curl jq ];
    text = ''
      token=$(cat "$CREDENTIALS_DIRECTORY/token")
      failures=0
      while read -r _check key file; do
        if [ -f "$file" ] && [ "$(( $(date +%s) - $(stat -c %Y "$file") ))" -lt 900 ]; then
          state=$(sed -n 1p "$file")
          message=$(sed -n 2p "$file")
        else
          state=fail
          message="collector produced no recent result"
        fi
        success=false
        [ "$state" = ok ] && success=true
        error=$(jq -rn --arg m "$message" '$m | @uri')
        if ! curl -fsS -m 20 -X POST -H "Authorization: Bearer $token" \
          "${cfg.gatusUrl}/api/v1/endpoints/$key/external?success=$success&error=$error" >/dev/null; then
          failures=$((failures + 1))
        fi
      done <<'CHECKS'
      ${lib.concatMapStringsSep "\n" (check: "${check} ${fleet.gatusKey hostName (fleet.label check)} ${resultFile check}") checkNames}
      CHECKS
      [ "$failures" -eq 0 ]
    '';
  };
in
{
  options.services.healthReport = {
    enable = lib.mkEnableOption "pushing host health results to Gatus";
    gatusUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://${fleet.server.tailnetAddress}:${toString fleet.server.gatusPort}";
    };
    tokenFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/secrets/health-report-token";
    };
    diskThreshold = lib.mkOption {
      type = lib.types.int;
      default = 90;
    };
    smart = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
    incus = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = config.virtualisation.incus.enable;
      };
      ignore = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
      };
    };
    extraChecks = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Checks written by other services: check name to result file (line 1 ok or fail, line 2 message).";
    };
    backups = lib.mkOption {
      default = { };
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          unit = lib.mkOption { type = lib.types.str; };
          maxAgeHours = lib.mkOption {
            type = lib.types.int;
            default = 26;
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = map (check: {
        assertion = builtins.match "[A-Za-z0-9 ,-]+" (fleet.label check) != null;
        message = "Gatus label for ${check} may only use letters, digits, spaces, commas and dashes so its push URL works";
      }) checkNames ++ [{
        assertion = (fleet.hosts.${hostName} or { checks = [ ]; }).checks == checkNames;
        message = "healthReport checks for ${hostName} (${toString checkNames}) must match modules/monitoring/fleet.nix so Gatus expects them";
      }];

      services.smartd = lib.mkIf cfg.smart {
        enable = true;
        notifications.wall.enable = false;
      };

      systemd.tmpfiles.rules = [
        "d ${stateDir} 0755 root root -"
        "d ${backupDir} 0755 root root -"
      ];

      systemd.services.health-collect = {
        description = "Collect host health results";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe collect;
          PrivateNetwork = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = "read-only";
          PrivateTmp = true;
          ReadWritePaths = [ stateDir ];
          RuntimeDirectory = "health-collect";
          Environment = [ "HOME=/run/health-collect" ];
        };
      };

      systemd.services.health-report = {
        description = "Push host health results to Gatus";
        wants = [ "health-collect.service" "network-online.target" ];
        after = [ "health-collect.service" "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe push;
          DynamicUser = true;
          LoadCredential = "token:${cfg.tokenFile}";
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

      systemd.timers.health-report = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2m";
          OnUnitActiveSec = "5m";
        };
      };
    }
    {
      systemd.services = lib.mapAttrs' (name: backup: lib.nameValuePair backup.unit {
        serviceConfig.ExecStopPost = [
          "+${pkgs.runtimeShell} -c '[ \"$$SERVICE_RESULT\" = success ] && ${pkgs.coreutils}/bin/touch ${backupDir}/${name}; true'"
        ];
      }) cfg.backups;
    }
  ]);
}
