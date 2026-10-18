pkgs: pkgs.mesa.overrideAttrs (old: {
  version = "26.3.0-rc1";
  src = pkgs.fetchFromGitLab {
    domain = "gitlab.freedesktop.org";
    owner = "mesa";
    repo = "mesa";
    rev = "mesa-26.3.0-rc1";
    hash = "sha256-0q4RbN1+YT1RXM1Cn2udRWzxSMEYQ2M+76DprKAFr4k=";
  };
  mesonFlags = map (f: if pkgs.lib.hasPrefix "-Dvulkan-layers=" f
    then builtins.replaceStrings [ "anti-lag," ] [ "" ] f
    else if pkgs.lib.hasPrefix "-Dvulkan-drivers=" f
    then builtins.replaceStrings [ ",virtio" ] [ "" ] f else f) old.mesonFlags;
})
