{ config, lib, pkgs, ... }:

{
  imports = [
    (
      let revision = "1069ce1dcac046b565cae5c0b2e5c5596a15c709"; in
      builtins.fetchTarball {
        url = "https://github.com/Jovian-Experiments/Jovian-NixOS/archive/${revision}.tar.gz";
        sha256 = "00wshxhj8rp5njpngxy1nz0figp6plc9nr7bwzs2gfgz6dwh7z9x";
      } + "/modules"
    )
  ];

  jovian.steam = {
    enable = true;
    autoStart = true;
    user = "twistedjoe";
    desktopSession = "plasma";
  };

  jovian.decky-loader.enable = true;
}
