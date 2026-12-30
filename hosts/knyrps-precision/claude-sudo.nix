{ pkgs, ... }:

let
  # Asks for the sudo password once, then runs claude as the normal user with
  # the extra claude-sudo group. Children inherit it; other processes don't.
  claude-sudo = pkgs.writeShellScriptBin "claude-sudo" ''
    groups="$(${pkgs.coreutils}/bin/id -G | ${pkgs.coreutils}/bin/tr ' ' ',')"

    # -k: always ask, ignoring cached credentials
    exec /run/wrappers/bin/sudo -k -E -p "[claude-sudo] password for %p: " -- \
      ${pkgs.util-linux}/bin/setpriv \
        --reuid="$(${pkgs.coreutils}/bin/id -u)" \
        --regid="$(${pkgs.coreutils}/bin/id -g)" \
        --groups="$groups,claude-sudo" \
      ${pkgs.coreutils}/bin/env \
        -u SUDO_USER -u SUDO_UID -u SUDO_GID -u SUDO_COMMAND \
        HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL="$SHELL" PATH="$PATH" \
      claude "$@"
  '';
in
{
  # Must stay without members: membership would grant passwordless sudo everywhere.
  users.groups.claude-sudo = { };

  security.sudo.extraRules = [
    {
      groups = [ "claude-sudo" ];
      commands = [ { command = "ALL"; options = [ "NOPASSWD" "SETENV" ]; } ];
    }
  ];

  environment.systemPackages = [ claude-sudo ];
}
