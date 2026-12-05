{
  server = {
    host = "birdperson";
    tailnetAddress = "100.117.204.63";
    port = 8100;
    dataDir = "/var/lib/restic";
    storage = "/home/twistedjoe/archives/restic";
  };

  clients = [ "tinkles" "birdperson" ];

  retention = [ "--keep-daily" "7" "--keep-weekly" "5" "--keep-monthly" "12" ];

  excludes = [
    "nix/var/nix/gcroots/auto"
    "var/lib/docker/overlay2"
    "var/lib/docker/image"
    "var/lib/docker/buildkit"
    "var/lib/docker/containerd"
    "var/lib/docker/tmp"
    "var/lib/containerd"
    "var/cache"
    "var/tmp"
    "tmp"
    "root/.cache"
    "home/*/.cache"
    "var/lib/qBittorrent/qBittorrent/downloads"
  ];
}
