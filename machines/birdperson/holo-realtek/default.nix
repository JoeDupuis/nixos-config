{ pkgs, lib, ... }:

let
  toggles = pkgs.writeShellApplication {
    name = "holo-realtek-firmware-toggles";
    runtimeInputs = with pkgs; [ iw coreutils findutils gnugrep ];
    text = builtins.readFile ./holo-realtek-firmware-toggles;
    checkPhase = "";
  };

  steamShim = pkgs.runCommand "holo-realtek-steam-shim" { } ''
    mkdir -p $out/bin/holo-polkit-helpers
    cat > $out/bin/holo-polkit-helpers/holo-realtek-firmware-toggles <<'EOF'
    #!/bin/sh
    case "$1 $2" in
      "set-low-latency-mode on"|"set-low-latency-mode 1"|"set-low-latency-mode true") mode=on ;;
      "set-low-latency-mode off"|"set-low-latency-mode 0"|"set-low-latency-mode false"|"reset ") mode=off ;;
      *) echo "unsupported: $*" >&2; exit 1 ;;
    esac
    exec ${pkgs.systemd}/bin/systemctl start "holo-realtek-low-latency@$mode.service"
    EOF
    chmod +x $out/bin/holo-polkit-helpers/holo-realtek-firmware-toggles
  '';
in
{
  boot.kernelPatches = [{
    name = "rtw89-debugfs";
    patch = null;
    structuredExtraConfig = with lib.kernel; { RTW89_DEBUGMSG = yes; RTW89_DEBUGFS = yes; };
  }];

  environment.systemPackages = [ toggles ];
  programs.steam.extraPackages = [ steamShim ];

  systemd.services."holo-realtek-low-latency@" = {
    description = "Steam Frame adapter low-latency mode %i";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${toggles}/bin/holo-realtek-firmware-toggles set-low-latency-mode %i";
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          /^holo-realtek-low-latency@(on|off)\.service$/.test(action.lookup("unit")) &&
          action.lookup("verb") == "start" && subject.user == "twistedjoe") {
        return polkit.Result.YES;
      }
    });
  '';
}
