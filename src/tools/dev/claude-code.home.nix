{ osConfig, config, lib, pkgs, ... }:

let
  cfg = config.features.claude-code;
  has = osConfig.host.has;
in
{
  options.features.claude-code.enable = lib.mkEnableOption "claude-code" // {
    default = has "coding";
  };

  config = lib.mkIf cfg.enable {
    # stable pins claude-code at the 26.05 branch-off and never bumps it, which
    # strands features gated on a minimum version (e.g. /remote-control)
    home.packages = [ pkgs.unstable.claude-code ];
  };
}
