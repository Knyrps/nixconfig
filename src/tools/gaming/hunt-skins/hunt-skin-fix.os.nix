{ config, lib, pkgs, ... }:

let
  cfg = config.features.hunt-skin-fix;

  # Hunt: Showdown 1896 stores the skin you picked per weapon in its CryEngine
  # player profile, as one attribute per skinnable item:
  #
  #   <Attr name="ActiveSkin/45"
  #         value="bornheim no.3|normal|0=legendary bornheim no.3 - aa - golden petal|normal|0"/>
  #
  # left of '=' is the base item, right of it the chosen skin; equal means
  # default. Those 531 entries are accompanied by a length field:
  #
  #   <Attr name="NumActiveSkins" value="0"/>
  #
  # GameHunt.dll sizes the array it loads from that counter (it sits next to
  # CUIMetaContainersManager::MetaDataInitSkinMap / MetaDataSetActiveSkinForItem),
  # so a 0 means the entries are written faithfully on exit and then ignored on
  # the next launch -- every weapon falls back to its default look.
  #
  # The counter gets zeroed on save. Likely cause: the profile is saved before
  # the item metadata finishes arriving from the backend -- Game.log shows
  # `CMetaDataBase::SetReleasePack ... loadDone: 0` at startup and `loadDone: 1`
  # only minutes later -- and under Proton that race is lost far more often
  # than on Windows. Nothing NixOS-specific: the file is plain btrfs state that
  # Steam never touches, and Hunt keeps nothing in Steam Cloud.
  #
  # So: restamp the counter from the entries actually present, immediately
  # before the game loads the profile.
  profileRel = "steamapps/common/Hunt Showdown 1896/USER/Profiles/default/attributes.xml";

  inherit (pkgs) coreutils gnugrep gnused gawk;

  fixer = pkgs.writeShellScriptBin "hunt-skin-fix" ''
    set -u

    cat=${coreutils}/bin/cat
    cp=${coreutils}/bin/cp
    grep=${gnugrep}/bin/grep
    mktemp=${coreutils}/bin/mktemp
    mv=${coreutils}/bin/mv
    rm=${coreutils}/bin/rm
    awk=${gawk}/bin/awk
    sed=${gnused}/bin/sed
    sort=${coreutils}/bin/sort
    tail=${coreutils}/bin/tail

    note() { echo "hunt-skin-fix: $*" >&2; }

    # Steam may have Hunt in any library; check the configured path first, then
    # every root listed in libraryfolders.vdf.
    find_profile() {
      ${lib.optionalString (cfg.profilePath != null) ''
        [ -f "${cfg.profilePath}" ] && { echo "${cfg.profilePath}"; return 0; }
      ''}
      for root in "$HOME/.local/share/Steam" "$HOME/.steam/steam" "$HOME/.steam/root"; do
        [ -f "$root/${profileRel}" ] && { echo "$root/${profileRel}"; return 0; }
        lf="$root/steamapps/libraryfolders.vdf"
        [ -r "$lf" ] || continue
        $grep -oE '"path"[[:space:]]+"[^"]+"' "$lf" 2>/dev/null \
          | $sed 's/.*"path"[[:space:]]*"//; s/"$//' \
          | while IFS= read -r lib; do
              [ -f "$lib/${profileRel}" ] && { echo "$lib/${profileRel}"; break; }
            done | $grep . && return 0
      done
      return 1
    }

    restamp() {
      profile=$(find_profile) || { note "no Hunt profile found, nothing to do"; return 0; }

      # Entries are indexed from 0, so the loader needs max index + 1. Counting
      # lines would under-read if the table ever had a hole in it.
      max=$($grep -o 'name="ActiveSkin/[0-9]*"' "$profile" 2>/dev/null \
            | $grep -o '[0-9]*' | $sort -n | $tail -1)
      case "''${max:-}" in
        ""|*[!0-9]*) note "no ActiveSkin entries in $profile, leaving it alone"; return 0 ;;
      esac
      want=$((max + 1))

      # Note the trailing quote: the value is not at end-of-line, so strip the
      # markup rather than anchoring a digit match.
      hits=$($grep -c 'name="NumActiveSkins"' "$profile" 2>/dev/null || echo 0)
      have=$($grep -o 'name="NumActiveSkins" value="[0-9]*"' "$profile" 2>/dev/null \
             | $sed 's/.*value="//; s/"$//' | $tail -1)
      if [ "$hits" = "1" ] && [ "''${have:-}" = "$want" ]; then
        note "NumActiveSkins already $want, nothing to do"
        return 0
      fi

      # Keep one rollback copy, then swap atomically: a crash mid-write must not
      # cost the user their whole settings file.
      $cp -p -- "$profile" "$profile.hunt-skin-fix.bak" 2>/dev/null || true

      tmp=$($mktemp -- "$profile.XXXXXX") || { note "mktemp failed"; return 1; }
      # One pass: rewrite the first counter in place (keeping its position in
      # the otherwise sorted list), drop any duplicates, and synthesise one
      # before the closing tag if the profile has none at all.
      $awk -v want="$want" '
        /<Attr name="NumActiveSkins" / {
          if (!seen) { sub(/value="[0-9]*"/, "value=\"" want "\""); seen = 1; print }
          next
        }
        /<\/Attributes>/ && !seen {
          print " <Attr name=\"NumActiveSkins\" value=\"" want "\"/>"; seen = 1
        }
        { print }
      ' < "$profile" > "$tmp"

      # Refuse to install a truncated, malformed or still-duplicated result.
      if [ ! -s "$tmp" ] \
         || [ "$($grep -c 'name="NumActiveSkins"' "$tmp")" != "1" ] \
         || ! $grep -q "\"NumActiveSkins\" value=\"$want\"" "$tmp" \
         || ! $grep -q '</Attributes>' "$tmp"; then
        note "rewrite looked wrong, keeping the original"
        $rm -f -- "$tmp"
        return 1
      fi

      $cp -p --attributes-only -- "$profile" "$tmp" 2>/dev/null || true
      $mv -f -- "$tmp" "$profile" || { note "could not replace $profile"; $rm -f -- "$tmp"; return 1; }
      note "NumActiveSkins ''${have:-missing} -> $want"
      return 0
    }

    # Never let a problem here stop the game from starting.
    restamp || true

    # With arguments we are a Steam %command% wrapper; without, a hand-run fixer.
    [ "$#" -gt 0 ] && exec "$@"
    exit 0
  '';
in
{
  options.features.hunt-skin-fix = {
    enable = lib.mkEnableOption "Hunt: Showdown weapon skin persistence fix" // {
      default = config.features.steam.enable;
    };

    profilePath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/mnt/games/SteamLibrary/${profileRel}";
      description = ''
        Path to Hunt's attributes.xml. Null auto-discovers it from the Steam
        libraries listed in libraryfolders.vdf.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = fixer;
      description = "The hunt-skin-fix wrapper.";
    };
  };

  config = lib.mkIf cfg.enable {
    # /run/current-system/sw/bin is visible inside Steam's FHS env, so the Steam
    # launch option can name the wrapper by absolute path:
    #   ... MANGOHUD=1 /run/current-system/sw/bin/hunt-skin-fix %command%
    environment.systemPackages = [ fixer ];
  };
}
