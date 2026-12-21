{ osConfig, config, lib, pkgs, ... }:

let
  cfg = osConfig.features.hitman-guide-remote;

  bindsFile = "${config.home.homeDirectory}/.config/niri/hitman-binds.kdl";

  # niri-flake writes niri/config.kdl from a store derivation, so there is no
  # option to append a raw node. Rebuild that derivation with the include line
  # on the end and force it in.
  #
  # optional=true is load-bearing: niri-flake runs `niri validate` at *build*
  # time, and a missing non-optional include is a hard parse error, so without
  # it every rebuild would fail in the sandbox where this file cannot exist.
  configWithInclude = pkgs.runCommand "config.kdl"
    {
      base = config.programs.niri.finalConfig;
      passAsFile = [ "base" ];
      buildInputs = [ osConfig.programs.niri.package ];
    }
    ''
      cat "$basePath" > config.kdl
      cat >> config.kdl <<'KDL'

      // Hitman guide remote: four numpad binds, written only while the game
      // runs. Empty the rest of the time. niri merges binds across included
      // files and watches them, so this adds and removes exactly those binds.
      include "${bindsFile}" optional=true
      KDL
      niri validate -c config.kdl
      cp config.kdl $out
    '';
in
lib.mkIf (cfg.enable && osConfig.features.niri.enable) {
  xdg.configFile.niri-config.source = lib.mkForce configWithInclude;

  # Second safety net for the keys. The wrapper releases them in a trap on
  # EXIT/INT/TERM, which covers everything except SIGKILL and a hard crash --
  # if that happens the binds would otherwise survive into the next login.
  systemd.user.services.hitman-guide-binds-reset = {
    Unit = {
      Description = "Release the Hitman guide numpad binds";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${cfg.package}/bin/hitman-guide-remote --release";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Fallback for the case where Steam's %command% returns before the game does.
  # Deliberately not wantedBy anything: start and stop it by hand.
  #   systemctl --user start hitman-guide-remote
  #   systemctl --user stop  hitman-guide-remote
  # This runs the helper only -- it does not touch the binds, so pair it with
  # `hitman-guide-remote` (no arguments) if you want the numpad too.
  systemd.user.services.hitman-guide-remote = {
    Unit.Description = "Hitman guide remote control helper (127.0.0.1:${toString cfg.port})";
    Service = {
      ExecStart = cfg.helper;
      Restart = "no";
    };
  };
}
