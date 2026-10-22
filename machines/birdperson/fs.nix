{ config, lib, pkgs, ... }:
let
  usbKey = {
    keyFile = "/dev/disk/by-id/usb-USB_SanDisk_3.2Gen1_03046430120620024044-0:0";
    keyFileSize = 4096;
    keyFileOffset = 4294967296;
    keyFileTimeout = 10;
  };
in
{
  boot.initrd.availableKernelModules = [ "uas" ];

  boot.initrd.luks.devices = {
    LUKS-BIRDPERSON-ROOT = usbKey // {
      device = "/dev/disk/by-partlabel/BIRDPERSON-ROOT";
      allowDiscards = true;
    };

    LUKS-BIRDPERSON-ROOT-2 = usbKey // {
      device = "/dev/disk/by-partlabel/BIRDPERSON-ROOT-2";
      allowDiscards = true;
    };


    LUKS-BIRDPERSON-ARCHIVES = usbKey // {
      device = "/dev/disk/by-partlabel/BIRDPERSON-ARCHIVES";
      allowDiscards = true;
    };

    LUKS-BIRDPERSON-STORAGE = usbKey // {
      device = "/dev/disk/by-uuid/9488ce4f-c1a2-4446-8d7c-4ae242fc86a3";
      allowDiscards = true;
    };

  };



  fileSystems."/" =
    { device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
    };

  fileSystems."/home/twistedjoe/archives" =
    { device = "/dev/disk/by-label/archives";
      fsType = "ext4";
    };
  fileSystems."/mnt/storage" =
    { device = "/dev/disk/by-label/storage";
      fsType = "ext4";
    };

  fileSystems."/boot" =
    { device = "/dev/disk/by-partlabel/EFI-BIRDPERSON";
      fsType = "vfat";
    };

  swapDevices =
    [ { device = "/dev/disk/by-label/swap"; }
    ];
}
