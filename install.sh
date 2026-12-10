#!/bin/bash
# Installs or updates opencode-sandbox on this Mac. Safe to re-run: your config files are kept,
# the scripts, image, pf rules and sudoers entry are refreshed. See README.md.
set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"
OCS_HOME="${OCS_HOME:-$HOME/.config/opencode-sandbox}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
LAUNCHER="$OCS_HOME/lib/opencode-sandbox"
ANCHOR=com.apple/ocs
PF_FILE=/etc/pf.anchors/ocs
SUDOERS=/etc/sudoers.d/opencode-sandbox

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
ask()  { local a; read -r -p "$1 [$2]: " a </dev/tty; echo "${a:-$2}"; }

# ---- 1. platform and Apple's container -----------------------------------------------------------------
say "Checking this Mac"
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || die "needs an Apple silicon Mac"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || die "needs macOS 26 (Tahoe) or later"

if ! command -v container >/dev/null 2>&1; then
  command -v brew >/dev/null 2>&1 \
    || die "install Apple's container first (https://github.com/apple/container/releases) or install Homebrew"
  say "Installing Apple's container with Homebrew"
  brew install container
fi
container system status >/dev/null 2>&1 || { say "Starting the container engine"; container system start --enable-kernel-install; }
echo "container $(container --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"

# ---- 2. files ------------------------------------------------------------------------------------------
say "Installing files into $OCS_HOME"
mkdir -p "$OCS_HOME/lib" "$OCS_HOME/plugins"
cp "$REPO/bin/opencode-sandbox" "$REPO/bin/ocs-clipboard" "$REPO/image/Dockerfile" "$REPO/image/ocs-entry" "$REPO/image/sandbox.md" \
   "$REPO/templates/pf.conf.in" "$OCS_HOME/lib/"
chmod 0755 "$LAUNCHER" "$OCS_HOME/lib/ocs-clipboard" "$OCS_HOME/lib/ocs-entry"
[ -f "$OCS_HOME/extra-packages.txt" ] || cp "$REPO/templates/extra-packages.txt" "$OCS_HOME/"

# ---- 3. first-time configuration -----------------------------------------------------------------------
if [ ! -f "$OCS_HOME/config.env" ] || [ ! -f "$OCS_HOME/opencode.jsonc" ]; then
  [ -t 0 ] || [ -r /dev/tty ] || die "first install needs a terminal to ask for the model server"
  say "Configuring the model server"
  url=""
  while [ -z "$url" ]; do
    url="$(ask "OpenAI-compatible base URL, as reachable from this Mac's LAN" "http://192.168.1.10:8000/v1")"
    case "$url" in
      *://localhost*|*://127.*|*://\[::1\]*)
        warn "localhost is the VM itself inside the sandbox. Use the server's LAN IP (this Mac's own, if it runs here)."
        url="" ;;
    esac
  done
  url="${url%/}"
  ids="$(curl -fsS --max-time 5 "$url/models" 2>/dev/null | grep -o '"id" *: *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' || true)"
  if [ -n "$ids" ]; then
    echo "Models on the server:"; echo "$ids" | nl -w3 -s') '
    n="$(ask "Pick a model" 1)"
    model="$(echo "$ids" | sed -n "${n}p")"; [ -n "$model" ] || model="$n"
  else
    warn "could not list $url/models (server down?)"
    model="$(ask "Model ID" "my-model")"
  fi
  mname="$(ask "Display name" "$model")"
  ctx="$(ask "Context window (tokens)" 131072)"
  out="$(ask "Max output (tokens)" 32768)"
  cmd="$(ask "Command name" opencode-sandbox)"

  esc() { printf '%s' "$1" | sed -e 's/[|&\\]/\\&/g'; }
  if [ ! -f "$OCS_HOME/config.env" ]; then
    sed -e "s|@MODEL_URL@|$(esc "$url")|" -e "s|@MODEL_ID@|$(esc "$model")|g" -e "s|@COMMAND@|$(esc "$cmd")|" \
      "$REPO/templates/config.env" > "$OCS_HOME/config.env"
  fi
  if [ ! -f "$OCS_HOME/opencode.jsonc" ]; then
    sed -e "s|@MODEL_ID@|$(esc "$model")|g" -e "s|@MODEL_NAME@|$(esc "$mname")|" \
        -e "s|@CONTEXT@|$ctx|" -e "s|@OUTPUT@|$out|" "$REPO/templates/opencode.jsonc" > "$OCS_HOME/opencode.jsonc"
  fi
  echo "Wrote $OCS_HOME/config.env and $OCS_HOME/opencode.jsonc (edit them any time)."
fi

OCS_COMMAND=opencode-sandbox OCS_SBX_SUBNET=192.168.65.0/24 OCS_WEB_SUBNET=192.168.66.0/24 OCS_CLIPBOARD=off
profile() { :; }   # model server profiles: the launcher reads and checks them
. "$OCS_HOME/config.env"
[ "$OCS_CLIPBOARD" = on ] && ! python3 -c '' >/dev/null 2>&1 \
  && warn "OCS_CLIPBOARD=on needs python3 (xcode-select --install or brew install python)"

# ---- 4. command ----------------------------------------------------------------------------------------
say "Linking $BIN_DIR/$OCS_COMMAND"
mkdir -p "$BIN_DIR"
ln -sf "$LAUNCHER" "$BIN_DIR/$OCS_COMMAND"
case ":$PATH:" in *":$BIN_DIR:"*) ;; *) warn "$BIN_DIR is not on your PATH. Add it to your shell profile." ;; esac

# ---- 5. subnet sanity ----------------------------------------------------------------------------------
for pair in "ocs $OCS_SBX_SUBNET" "ocs-web $OCS_WEB_SUBNET"; do
  set -- $pair
  case "$2" in */24) ;; *) die "$2: the container subnets must be /24" ;; esac
  existing="$(container network ls 2>/dev/null | awk -v s="$2" -v n="$1" '$2 == s && $1 != n {print $1}')"
  [ -z "$existing" ] || die "subnet $2 is already used by the container network '$existing'. Delete it or change config.env."
  if ! container network inspect "$1" >/dev/null 2>&1; then
    prefix="${2%.*}"
    ! ifconfig | grep -q "inet ${prefix//./\\.}\." || die "subnet $2 overlaps a network this Mac is on. Change it in config.env."
  fi
done

# ---- 6. image ------------------------------------------------------------------------------------------
say "Building the sandbox image"
"$LAUNCHER" --build-only

# ---- 7. pf rules and sudoers (needs your password) -----------------------------------------------------
say "Installing the pf rules and the sudoers entry (asks for your password)"
user="$(id -un)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
"$LAUNCHER" --print-pf > "$tmp/pf"
cat > "$tmp/sudoers" <<EOF
# opencode-sandbox: let $user check, load and fill the sandbox pf anchor without a password.
$user ALL=(root) NOPASSWD: /sbin/pfctl -s info, /sbin/pfctl -E, \\
    /sbin/pfctl -a $ANCHOR -s rules, /sbin/pfctl -a $ANCHOR -f $PF_FILE, \\
    /sbin/pfctl -a $ANCHOR -t ocs_allow -T add *, /sbin/pfctl -a $ANCHOR -t ocs_allow -T delete *
EOF
/usr/sbin/visudo -cqf "$tmp/sudoers" || die "generated sudoers entry is invalid"
sudo install -m 0644 -o root -g wheel "$tmp/pf" "$PF_FILE"
sudo install -m 0440 -o root -g wheel "$tmp/sudoers" "$SUDOERS"
sudo /sbin/pfctl -a "$ANCHOR" -f "$PF_FILE" 2>/dev/null
sudo /sbin/pfctl -s info 2>/dev/null | grep -q '^Status: Enabled' || sudo /sbin/pfctl -E >/dev/null 2>&1
sudo -k
sudo -n /sbin/pfctl -a "$ANCHOR" -s rules >/dev/null 2>&1 \
  || die "the sudoers entry does not work (is /etc/sudoers.d included by /etc/sudoers?)"

# ---- 8. verify -----------------------------------------------------------------------------------------
say "Checking the network policy"
"$LAUNCHER" --check || warn "the check failed, see above. The model server must be reachable for it to pass."

say "Done"
cat <<EOF
Start a session:   cd <project> && $OCS_COMMAND            (default mode: $OCS_MODE)
Other modes:       $OCS_COMMAND --sandbox | --web | --open
Allow a host:      $OCS_COMMAND 10.0.0.5 example.internal
Configuration:     $OCS_HOME/{config.env,opencode.jsonc,extra-packages.txt}
EOF
