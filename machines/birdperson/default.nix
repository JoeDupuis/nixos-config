{ config, pkgs, ... }:

{
  imports = [
    ./holo-realtek
    ./hardware-configuration.nix
    ../../profiles/desktop.nix
    ../../modules/bluetooth.nix
    ../../modules/incus.nix
    # ../../modules/i3-xfce.nix
    ../../modules/claude-code.nix
    ../../modules/plasma.nix
    ../../modules/jovian.nix
    ../../modules/monitoring/agent.nix
    ../../modules/auto-update.nix
    ../../modules/backup/server.nix
    ../../modules/backup/incus-containers.nix
  ];

  services.autoUpdate = {
    enable = true;
    onCalendar = "Wed *-*-* 04:00:00";
    gatusGroups = [ "birdperson" ];
  };

  networking.hostName = "birdperson";

  jovian.hardware.has.amd.gpu = true;

  hardware.graphics.package = import ./mesa-26.3.nix pkgs;
  hardware.graphics.package32 = import ./mesa-26.3.nix pkgs.pkgsi686Linux;

  nixpkgs.overlays = [
    (final: prev: {
      gamescope = prev.gamescope.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./gamescope-pipewire-node-name.patch ./gamescope-pipewire-dmabuf-only.patch ];
      });
    })
  ];

  boot.kernelPackages = pkgs.linuxPackages_latest;
  # boot.kernelPatches = [ { name = "amdgpu-ctx-priority-any"; patch = ./amdgpu-ctx-priority-any.patch; } ];

  hardware.wirelessRegulatoryDatabase = true;
  boot.extraModprobeConfig = "options cfg80211 ieee80211_regdom=CA";

  programs.steam.remotePlay.openFirewall = true;
  networking.firewall.trustedInterfaces = [ "wlp0s20f0u2" ];

  networking.networkmanager.enable = true;

  security.rtkit.enable = true;

  systemd.user.units."drkonqi-coredump-launcher.socket".enable = false;

  # systemd.network = {
  #   enable = true;
  #   wait-online.enable = false;
  #   networks."10-lan" = {
  #     matchConfig.Name = "enp0s31f6";
  #     address = [
  #       "192.168.8.30/24"
  #     ];
  #     networkConfig = {
  #       Gateway = "192.168.8.1";
  #       DNS = "192.168.8.1";
  #     };
  #   };
  # };


  boot.loader.timeout = 1;

  boot.kernelParams = [ "amdgpu.gpu_recovery=1" ];

  systemd.settings.Manager = {
    WatchdogDevice = "/dev/watchdog0";
    RuntimeWatchdogSec = "30s";
  };

  boot.loader.grub = {
    enable = true;
    device = "nodev";
    efiSupport = true;
    configurationLimit = 5;
    useOSProber = true;
    # extraEntries = ''
    #   menuentry "Windows1" {
    #     insmod part_gpt
    #     insmod chain
    #     insmod ntfs
    #     insmod fat
    #     insmod search_fs_uuid
    #     search --fs-uuid --set=root 7cb2e367-01
    #     chainloader /EFI/bootmgr.efi
    #   }
    #   menuentry "Windows2" {
    #     insmod part_gpt
    #     insmod chain
    #     insmod ntfs
    #     insmod fat
    #     insmod search_fs_uuid
    #     search --fs-uuid --set=root 7cb2e367-01
    #     chainloader /bootmgr.efi
    #   }
    #   menuentry "Windows3" {
    #     insmod part_gpt
    #     insmod chain
    #     insmod ntfs
    #     insmod fat
    #     insmod search_fs_uuid
    #     search --fs-uuid --set=root 1a8da801-8f3a-4a17-a7fd-f253146cd8a1
    #     chainloader /EFI/bootmgr.efi
    #   }
    # '';

    efiInstallAsRemovable = true;
  };
  #boot.loader.efi.canTouchEfiVariables = true;

  # services.synergy.server = {
  #   enable = true;
  #   autoStart = false;
  #   address = "192.168.122.1";
  # };

  environment.etc."synergy-server.conf".source = ./synergy-server.conf;

  #24800 synergy
  networking.firewall.interfaces.virbr0.allowedTCPPorts = [24800];




  services.borgbackup.jobs = {
    twistedjoe = {
      encryption.mode = "none";
      repo = "/home/twistedjoe/archives/borg_backup";
      user = "twistedjoe";
      group = "users";
      paths = [
        "/home/twistedjoe/Downloads"
        "/home/twistedjoe/Documents"
        "/home/twistedjoe/Pictures"
        "/home/twistedjoe/Videos"
        "/home/twistedjoe/Music"
        "/home/twistedjoe/Desktop"
        "/home/twistedjoe/Public"
        "/home/twistedjoe/.config/chromium"
      ];
      compression = "lz4";
    };
  };

  services.healthReport = {
    incus.ignore = [ "cloudflared" "maintenance" ];
    backups.twistedjoe.unit = "borgbackup-job-twistedjoe";
  };


  # This value determines the NixOS release with which your system is to be
  # compatible, in order to avoid breaking some software such as database
  # servers. You should change this only after NixOS release notes say you
  # should.
  system.stateVersion = "19.09"; # Did you read the comment?
}
