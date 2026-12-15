{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.features.atuin;
  # stable's atuin (18.15) is older than the one that last wrote the local db
  # and refuses to open it: "migration ... was previously applied but is
  # missing in the resolved migrations". take it from unstable until stable
  # catches up, same nixpkgs noctalia already pulls in.
  unstable = import inputs.noctalia.inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
  };
in
{
  options.features.atuin.enable = lib.mkEnableOption "atuin" // {
    default = true;
  };

  config = lib.mkIf cfg.enable {
    programs.atuin = {
      enable = true;
      package = unstable.atuin;
      flags = [ "--disable-ctrl-r" "--disable-up-arrow" ];
      settings.update_check = false;
    };
  };
}
