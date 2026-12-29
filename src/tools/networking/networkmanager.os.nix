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

    # with wifi and ethernet on one subnet, both answer ARP for each other's
    # addresses, so the router can send replies down whichever link is idle
    boot.kernel.sysctl = {
      "net.ipv4.conf.all.arp_ignore" = 1;
      "net.ipv4.conf.all.arp_announce" = 2;
    };
  };
}
