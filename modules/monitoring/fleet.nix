rec {
  labels = {
    disk-space = "Disks under 90 percent full";
    failed-units = "No crashed or failed services";
    smart = "Disks healthy per SMART, no bad sectors";
    incus = "All incus containers running";
    backup-twistedjoe = "Borg backup of home succeeded in last 26h";
    downloads = "No stuck downloads or blocked imports";
  };

  label = check: labels.${check} or check;

  gatusKey = group: name:
    let clean = s: builtins.replaceStrings [ " " "/" "_" "," "." "#" "+" "&" ] [ "-" "-" "-" "-" "-" "-" "-" "-" ] (builtins.replaceStrings [ "A" "B" "C" "D" "E" "F" "G" "H" "I" "J" "K" "L" "M" "N" "O" "P" "Q" "R" "S" "T" "U" "V" "W" "X" "Y" "Z" ] [ "a" "b" "c" "d" "e" "f" "g" "h" "i" "j" "k" "l" "m" "n" "o" "p" "q" "r" "s" "t" "u" "v" "w" "x" "y" "z" ] s);
    in "${clean group}_${clean name}";

  server = {
    host = "tinkles";
    tailnetAddress = "100.120.241.49";
    lanAddress = "192.168.8.40";
    gatusPort = 8095;
    beszelPort = 8090;
  };

  hosts = {
    tinkles = {
      checks = [ "disk-space" "failed-units" "smart" "incus" ];
    };
    birdperson = {
      checks = [ "disk-space" "failed-units" "smart" "incus" "backup-twistedjoe" ];
    };
    plex = {
      lanAddress = "192.168.8.50";
      checks = [ "disk-space" "failed-units" "downloads" ];
    };
  };
}
