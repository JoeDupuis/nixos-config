{
  server = {
    host = "tinkles";
    tailnetAddress = "100.120.241.49";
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
  };
}
