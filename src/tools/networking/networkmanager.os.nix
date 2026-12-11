{ config, lib, ... }:

let
  cfg = config.features.networkmanager;
  has = config.host.has;
in
{
  options.features.networkmanager.enable = lib.mkEnableOption "networkmanager" // {
    default = has "networkmanager";
  };

  config = lib.mkIf cfg.enable {
    networking.networkmanager.enable = true;
    networking.networkmanager.wifi.powersave = false;

    # without a country set, the kernel falls back to the restrictive "world" regdomain
    hardware.wirelessRegulatoryDatabase = true;
    boot.extraModprobeConfig = ''
      options cfg80211 ieee80211_regdom=DE
    '';
  };
}
