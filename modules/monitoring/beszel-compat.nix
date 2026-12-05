{ ... }:
let
  pinned = import ./pinned.nix;
in
{
  imports = [
    "${pinned.src}/nixos/modules/services/monitoring/beszel-hub.nix"
    "${pinned.src}/nixos/modules/services/monitoring/beszel-agent.nix"
  ];
}
