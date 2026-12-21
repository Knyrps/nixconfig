{ config, lib, pkgs, ... }:

let
  cfg = config.features.hitman-guide-remote;

  # Vendored from Knyrps/hitman-guide, extras/hotkeys/helper.py @ 05c3066d1
  # (the commit that added /skip). Copied rather than taken as a flake input:
  # that repo is 157M, 151M of it data/, for one 84-line stdlib script.
  # Refresh with: cp ~/code/hitman/hitman-guide/extras/hotkeys/helper.py .
  helperSrc = ./helper.py;

  python = "${pkgs.python3}/bin/python3";
  curl = "${pkgs.curl}/bin/curl";
  niri = "${config.programs.niri.package}/bin/niri";

  port = toString cfg.port;

  # Written while the game runs, emptied otherwise. niri pulls this in through
  # an `include ... optional=true` line (see hitman-guide-remote.home.nix) and
  # watches it, so writing/emptying it adds/removes exactly these four binds:
  # niri merges binds across files and only replaces on key conflict.
  bindsFile = "$HOME/.config/niri/hitman-binds.kdl";

  remote = pkgs.writeShellScriptBin "hitman-guide-remote" ''
    set -u

    binds="${bindsFile}"
    helper_pid=""
    released=0

    reload() {
      # niri watches included files, so this is belt and braces -- but it makes
      # the release instant instead of filesystem-event-latency instant.
      if [ -n "''${NIRI_SOCKET:-}" ] && ${niri} msg action load-config-file >/dev/null 2>&1; then
        return 0
      fi
      for sock in /run/user/"$(${pkgs.coreutils}/bin/id -u)"/niri.*.sock; do
        [ -e "$sock" ] || continue
        NIRI_SOCKET="$sock" ${niri} msg action load-config-file >/dev/null 2>&1 || true
      done
      return 0
    }

    # Truncate, never delete: the include is optional=true so a missing file is
    # only a warning, but keeping it present keeps niri's watcher on it.
    clear_binds() {
      ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$binds")" 2>/dev/null || true
      ${pkgs.coreutils}/bin/printf '%s\n' "// hitman-guide-remote: no binds active" > "$binds" 2>/dev/null || true
      reload
    }

    write_binds() {
      ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$binds")" 2>/dev/null || true
      ${pkgs.coreutils}/bin/cat > "$binds" <<'KDL'
    // Written by hitman-guide-remote while HITMAN runs. Emptied when it exits.
    // allow-inhibiting=false: fires even if the fullscreen game asks the
    // compositor to hold back shortcuts. repeat=false: holding a key must not
    // re-fire -- tick on an already-ticked row takes the tick back.
    binds {
        KP_Subtract allow-inhibiting=false repeat=false { spawn "${curl}" "-s" "http://127.0.0.1:${port}/back"; }
        KP_Add      allow-inhibiting=false repeat=false { spawn "${curl}" "-s" "http://127.0.0.1:${port}/next"; }
        KP_1        allow-inhibiting=false repeat=false { spawn "${curl}" "-s" "http://127.0.0.1:${port}/tick"; }
        KP_2        allow-inhibiting=false repeat=false { spawn "${curl}" "-s" "http://127.0.0.1:${port}/skip"; }
    }
    KDL
      reload
    }

    # Only the no-argument (hand-run) mode talks; under Steam the game owns stdout.
    verbose=0
    say() { [ "$verbose" = 1 ] && printf '%s\n' "$*" >&2; return 0; }

    release() {
      [ "$released" = 1 ] && return 0
      released=1
      clear_binds
      if [ -n "$helper_pid" ]; then
        kill "$helper_pid" 2>/dev/null || true
      fi
      say "released: numpad back to normal, helper stopped"
      return 0
    }

    # Release the numpad by hand, also used by the per-session reset unit.
    if [ "''${1:-}" = "--release" ]; then
      clear_binds
      exit 0
    fi

    [ "$#" -eq 0 ] && verbose=1

    ping() { ${curl} -sf -m 1 "http://127.0.0.1:${port}/ping" >/dev/null 2>&1; }

    # Armed before anything is written, so every exit path releases the keys:
    # normal exit, Ctrl+C, and systemd/Steam terminating us. Only SIGKILL can
    # get past this -- that case is caught by the per-session reset unit.
    # INT/TERM exit right away rather than falling through: bash defers a trap
    # until the running foreground command finishes, so the game is started as
    # a background job and waited on (below), which keeps the release immediate.
    trap 'release; exit 130' INT
    trap 'release; exit 143' TERM
    trap 'release' EXIT

    # Requirement: start from a known-clean state, never inherit stale binds.
    clear_binds

    # Steam runs %command% inside its FHS env with LD_PRELOAD / LD_LIBRARY_PATH
    # pointing at the Steam runtime; Python picks those up and dies on glibc or
    # libstdc++ mismatches. Cleared for the helper only -- "$@" (the game) keeps
    # the full Steam environment.
    if ! ping; then
      ${pkgs.coreutils}/bin/env -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT \
        ${python} ${helperSrc} ${port} >/dev/null 2>&1 &
      helper_pid=$!
      i=0
      while [ "$i" -lt 50 ]; do
        ping && break
        ${pkgs.coreutils}/bin/sleep 0.1
        i=$((i + 1))
      done
      if ping; then
        say "helper:  http://127.0.0.1:${port}  (started)"
      else
        say "helper:  FAILED to come up on port ${port} -- is something else on it?"
      fi
    else
      say "helper:  http://127.0.0.1:${port}  (was already running, left alone)"
    fi

    write_binds
    say "numpad:  -  back     +  next     1  tick     2  skip"
    say 'guide:   More -> Settings -> tick "Remote control", port ${port}'

    # No args: run until Ctrl+C, for testing the helper without the game.
    if [ "$#" -eq 0 ]; then
      say "Ctrl+C releases the keys and stops the helper."
      ${pkgs.coreutils}/bin/sleep infinity &
      wait "$!"
      exit 0
    fi

    # Backgrounded on purpose: `wait` is interruptible, so INT/TERM release the
    # numpad the moment they arrive instead of after the game has quit.
    "$@" &
    child=$!
    wait "$child"
    status=$?
    release
    exit "$status"
  '';
in
{
  options.features.hitman-guide-remote = {
    # Not derived from the gaming role on purpose: HITMAN and the guide live on
    # knyrps-precision only. Switch it on per host.
    enable = lib.mkEnableOption "hitman guide remote control";

    port = lib.mkOption {
      type = lib.types.port;
      default = 47047;
      description = ''
        Port the helper listens on, 127.0.0.1 only. Must match the port in the
        guide under More -> Settings -> Remote control.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = remote;
      description = "The hitman-guide-remote wrapper.";
    };

    bindsFile = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "$HOME/.config/niri/hitman-binds.kdl";
      description = "Mutable niri include holding the four numpad binds.";
    };

    helper = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "${python} ${helperSrc} ${port}";
      description = "Command line that runs the helper in the foreground.";
    };
  };

  config = lib.mkIf cfg.enable {
    # /run/current-system/sw/bin is visible inside Steam's FHS env, so the
    # Steam launch option can name the wrapper by absolute path.
    environment.systemPackages = [ remote pkgs.curl ];
  };
}
