rec {
  labels = {
    disk-space = "Disks under 90 percent full";
    failed-units = "No crashed or failed services";
    smart = "Disks healthy per SMART, no bad sectors";
    incus = "All incus containers running";
    backup-twistedjoe = "Borg backup of home succeeded in last 26h";
    backup-containers = "Container backups succeeded in last 26h";
    downloads = "No stuck downloads or blocked imports";
    updates = "NixOS release supported, packages updated in last 30 days";
    tailscale-key = "Tailscale login valid for 14 more days";
    container-updates = "Containers on supported NixOS and auto-updating";
  };

  areas = {
    disk-space = "uptime";
    failed-units = "uptime";
    smart = "uptime";
    incus = "uptime";
    downloads = "media";
    updates = "updates";
    tailscale-key = "security";
    container-updates = "updates";
  };

  area = check: areas.${check} or (if builtins.substring 0 7 check == "backup-" then "backups" else "uptime");

  quiet = [ "updates" "container-updates" ];

  label = check: labels.${check} or check;

  gatusKey = group: name:
    let clean = s: builtins.replaceStrings [ " " "/" "_" "," "." "#" "+" "&" ] [ "-" "-" "-" "-" "-" "-" "-" "-" ] (builtins.replaceStrings [ "A" "B" "C" "D" "E" "F" "G" "H" "I" "J" "K" "L" "M" "N" "O" "P" "Q" "R" "S" "T" "U" "V" "W" "X" "Y" "Z" ] [ "a" "b" "c" "d" "e" "f" "g" "h" "i" "j" "k" "l" "m" "n" "o" "p" "q" "r" "s" "t" "u" "v" "w" "x" "y" "z" ] s);
    in "${clean group}_${clean name}";

  server = {
    host = "tinkles";
    tailnetAddress = "100.120.241.49";
    lanAddress = "192.168.8.40";
    gatusPort = 8095;
    statusPagePort = 80;
    beszelPort = 8090;
  };

  hosts = {
    tinkles = {
      checks = [ "disk-space" "failed-units" "updates" "tailscale-key" "container-updates" "smart" "incus" "backup-containers" ];
    };
    birdperson = {
      checks = [ "disk-space" "failed-units" "updates" "tailscale-key" "smart" "incus" "backup-containers" "backup-twistedjoe" ];
    };
    plex = {
      lanAddress = "192.168.8.50";
      checks = [ "disk-space" "failed-units" "updates" "tailscale-key" "downloads" ];
    };
  };
}
