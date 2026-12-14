{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.features.steam;
  has = config.host.has;
in
{
  options.features.steam.enable = lib.mkEnableOption "steam" // {
    default = has "ui" && has "gaming";
  };

  config = lib.mkIf cfg.enable {
    # Millennium's own flake was deleted upstream (Dec 2026): it's packaged in
    # nixpkgs now, but only on unstable. Take the package from Noctalia's
    # unstable nixpkgs (already an input) and wrap *stable* steam with it,
    # using nixpkgs' own steamWithMillennium expression.
    nixpkgs.overlays = [
      (final: prev:
        let
          unstable = inputs.noctalia.inputs.nixpkgs;
          unstablePkgs = import unstable { inherit (prev.stdenv.hostPlatform) system; };
        in {
          inherit (unstablePkgs) millennium;
          steamWithMillennium = final.callPackage
            "${unstable}/pkgs/by-name/st/steamWithMillennium/package.nix" { };
        })
    ];

    programs.steam = {
      enable = true;
      package = pkgs.steamWithMillennium;
      remotePlay.openFirewall = true;
      dedicatedServer.openFirewall = true;
      localNetworkGameTransfers.openFirewall = true;
      extraCompatPackages = with pkgs; [
        (proton-ge-bin.overrideAttrs (old: let
          version = "GE-Proton11-11";
          variants = {
            "x86_64-linux" = {
              toolName = "${version}-x86_64";
              src = fetchzip {
                url = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${version}/${version}-x86_64.tar.gz";
                hash = "sha256-3tVgf83IkteFtVo/bHd4yG1xCtPeuW8FXaTrHOLjvKQ=";
              };
            };
            "aarch64-linux" = {
              toolName = "${version}-aarch64";
              src = fetchzip {
                url = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${version}/${version}-aarch64.tar.gz";
                hash = "sha256-ev2dO+vZAHmobs0OCLOODGerS3AfZIavWDr7Ftt3dUM=";
              };
            };
          };
        in {
          inherit version;
          src = variants.${stdenvNoCC.hostPlatform.system}.src;
        }))
      ];
    };
  };
}
