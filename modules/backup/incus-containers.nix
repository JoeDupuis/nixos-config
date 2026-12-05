{ config, lib, pkgs, ... }:
let
  settings = import ./settings.nix;
  hostName = config.networking.hostName;
  secrets = "/var/lib/secrets";
  stateDir = "/var/lib/incus-backup";
  skipFile = "${secrets}/incus-backup-skip";

  excludeFile = pkgs.writeText "incus-backup-excludes" (lib.concatStringsSep "\n" settings.excludes + "\n");

  backup = pkgs.writeShellApplication {
    name = "incus-backup";
    runtimeInputs = with pkgs; [ restic sqlite jq coreutils findutils gnugrep config.virtualisation.incus.package ];
    text = ''
      stage=${stateDir}/staging
      rm -rf "$stage"
      mkdir -p "$stage"

      if ! restic cat config >/dev/null 2>&1; then
        restic init
      fi

      skip=" "
      if [ -r ${skipFile} ]; then
        skip=" $(grep -v '^#' ${skipFile} | tr '\n' ' ') "
      fi

      failed=""

      backup_container() {
        local name=$1 info pool driver source rootfs out
        info=$(incus query "/1.0/instances/$name") || return 1
        pool=$(jq -r '.expanded_devices.root.pool' <<< "$info") || return 1
        driver=$(incus query "/1.0/storage-pools/$pool" | jq -r '.driver') || return 1
        if [ "$driver" != dir ]; then
          echo "$name: pool $pool uses $driver, only dir pools are supported" >&2
          return 1
        fi
        source=$(incus query "/1.0/storage-pools/$pool" | jq -r '.config.source') || return 1
        rootfs="$source/containers/$name/rootfs"
        out="$stage/$name"
        mkdir -p "$out/sqlite" || return 1

        incus config show "$name" --expanded > "$out/incus-config.yaml" || return 1

        while IFS= read -r -d "" db; do
          if [ "$(head -c 15 "$db" 2>/dev/null)" = "SQLite format 3" ]; then
            local rel=''${db#"$rootfs"/}
            mkdir -p "$out/sqlite/$(dirname "$rel")" || return 1
            if ! sqlite3 "$db" ".timeout 30000" ".backup '$out/sqlite/$rel'"; then
              echo "$name: could not copy $rel" >&2
              return 1
            fi
          fi
        done < <(find "$rootfs/var/lib" "$rootfs/root" "$rootfs/home" "$rootfs/srv" "$rootfs/opt" \
          \( -path "*/var/lib/docker/overlay2" -o -path "*/var/lib/docker/image" -o -path "*/var/lib/containerd" -o -path "*/.cache" \) -prune \
          -o -type f -size +0 \( -name "*.sqlite3" -o -name "*.sqlite" -o -name "*.db" \) -print0 2>/dev/null)

        (cd "$rootfs" && restic backup --tag container --tag "$name" --host "$name" \
          --exclude-file ${excludeFile} --exclude-caches --one-file-system --read-concurrency 1 \
          . "$out")
      }

      while read -r name; do
        [ -n "$name" ] || continue
        if [[ "$skip" == *" $name "* ]]; then
          echo "$name: skipped"
          continue
        fi
        echo "== $name"
        if ! backup_container "$name"; then
          failed="$failed $name"
        fi
      done < <(incus list --format csv --columns n)

      host_out="$stage/host"
      mkdir -p "$host_out"
      incus admin sql global .dump > "$host_out/incus-global.sql"
      if ! restic backup --tag host --host ${hostName} /etc/nixos ${secrets} "$host_out"; then
        failed="$failed host"
      fi

      rm -rf "$stage"

      if [ -n "$failed" ]; then
        echo "failed:$failed" >&2
        exit 1
      fi
    '';
  };
in
{
  services.healthReport.backups.containers.unit = "incus-backup";

  systemd.tmpfiles.rules = [ "d ${stateDir} 0700 root root -" ];

  systemd.services.incus-backup = {
    description = "Back up incus containers with restic";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "incus.service" ];
    unitConfig.ConditionPathExists = [ "${secrets}/restic-repository" "${secrets}/restic-password" ];
    environment = {
      RESTIC_REPOSITORY_FILE = "${secrets}/restic-repository";
      RESTIC_PASSWORD_FILE = "${secrets}/restic-password";
      RESTIC_CACHE_DIR = "/var/cache/restic";
      GOMAXPROCS = "1";
      GOMEMLIMIT = "400MiB";
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe backup;
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUWeight = 10;
      IOWeight = 10;
      CPUQuota = "100%";
      MemoryHigh = "600M";
      MemoryMax = "1G";
      CacheDirectory = "restic";
    };
  };

  systemd.timers.incus-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 03:30:00";
      RandomizedDelaySec = "30m";
      Persistent = true;
    };
  };
}
