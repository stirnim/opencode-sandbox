#!/bin/bash
# Removes opencode-sandbox from this Mac: command, pf rules, sudoers entry, networks and images.
# Keeps your configuration and sessions unless you pass --purge. Apple's container itself stays installed.
set -u

OCS_HOME="${OCS_HOME:-$HOME/.config/opencode-sandbox}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
purge=0; [ "${1:-}" = --purge ] && purge=1

OCS_COMMAND=opencode-sandbox OCS_IMAGE=ocs
[ -f "$OCS_HOME/config.env" ] && . "$OCS_HOME/config.env"

link="$BIN_DIR/$OCS_COMMAND"
[ -L "$link" ] && rm -f "$link" && echo "removed $link"

for n in ocs ocs-web; do
  container network inspect "$n" >/dev/null 2>&1 && container network rm "$n" >/dev/null && echo "removed network $n"
done
for img in $(container image ls 2>/dev/null | awk -v r="$OCS_IMAGE" '$1 == r || $1 ~ "/"r"$" {print $1":"$2}'); do
  container image rm "$img" >/dev/null && echo "removed image $img"
done

echo "removing the pf rules and the sudoers entry (asks for your password)"
sudo /sbin/pfctl -a com.apple/ocs -F all 2>/dev/null
sudo rm -f /etc/pf.anchors/ocs /etc/sudoers.d/opencode-sandbox

if [ "$purge" -eq 1 ]; then
  rm -rf "$OCS_HOME" "$HOME/.local/share/opencode-sandbox"
  echo "removed $OCS_HOME and all sessions"
else
  echo "kept $OCS_HOME and ~/.local/share/opencode-sandbox (use --purge to remove them)"
fi
