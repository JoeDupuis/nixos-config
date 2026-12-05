{ modulesPath, ... }:
let
  pinned = import ./pinned.nix;
  hasBeszel = builtins.pathExists (modulesPath + "/services/monitoring/beszel-hub.nix");
in
{
  imports = if hasBeszel then [ ] else [
    "${pinned.src}/nixos/modules/services/monitoring/beszel-hub.nix"
    "${pinned.src}/nixos/modules/services/monitoring/beszel-agent.nix"
  ];
}
