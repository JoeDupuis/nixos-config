{ config, lib, pkgs, ... }:
{
  imports = [
    <nixpkgs/nixos/modules/virtualisation/lxc-container.nix>
    ../../modules/auto-update.nix
  ]
  ++ lib.optional (builtins.pathExists ../../incus.nix) ../../incus.nix;

  networking = {
    hostName = "cloudflared";
    dhcpcd.enable = false;
    useDHCP = false;
    useHostResolvConf = false;
  };

  systemd.network = {
    enable = true;
    networks."50-eth0" = {
      matchConfig.Name = "eth0";
      networkConfig = {
        DHCP = "ipv4";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "routable";
    };
  };

  virtualisation.docker.enable = true;

  services.autoUpdate = {
    enable = true;
    onCalendar = (import ../../modules/monitoring/fleet.nix).containerUpdateTime "cloudflared";
  };

  system.stateVersion = "25.05";
}
