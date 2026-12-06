#!/bin/bash
# Installs or updates Roger in one go. Run it from a checkout (./install.sh) or without one:
#   bash <(gh api repos/yevgeniyo-ps/roger/contents/install.sh -H "Accept: application/vnd.github.raw")
set -euo pipefail

REPO="yevgeniyo-ps/roger"
# Where the source is kept between updates. A cache: if macOS clears it, the next run downloads it again.
DEST="${ROGER_DIR:-$HOME/Library/Caches/Roger/source}"
SIGN_ID="Roger Local Signing"

step() { printf "\n\033[1m==> %s\033[0m\n" "$*"; }
fail() { printf "\n\033[31m%s\033[0m\n" "$*" >&2; exit 1; }

# 1. macOS 15 or later
[[ "$(uname)" == Darwin ]] || fail "Roger runs on macOS only."
(( $(sw_vers -productVersion | cut -d. -f1) >= 15 )) || fail "Roger needs macOS 15 or later."

# 2. Xcode Command Line Tools (Swift and git)
if ! xcode-select -p >/dev/null 2>&1; then
  step "Installing Xcode Command Line Tools. Click Install in the window that opens…"
  xcode-select --install >/dev/null 2>&1 || true
  until xcode-select -p >/dev/null 2>&1; do sleep 10; done
fi

# 3. Source code: this checkout, or clone/update $DEST
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [[ -f "$SCRIPT_DIR/build.sh" && -d "$SCRIPT_DIR/.git" ]]; then
  DEST="$SCRIPT_DIR"
fi
if [[ -d "$DEST/.git" ]]; then
  step "Updating the source"
  git -C "$DEST" pull --ff-only
else
  step "Downloading the source"
  mkdir -p "$(dirname "$DEST")"
  if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
    gh repo clone "$REPO" "$DEST"
  else
    git clone "https://github.com/$REPO.git" "$DEST"
  fi
fi
cd "$DEST"

# 4. Claude Code, which Roger uses to fix and translate text
if ! command -v claude >/dev/null && [[ ! -x "$HOME/.local/bin/claude" ]]; then
  step "Claude Code is not installed. Roger needs it for Fix and Translate (Offline mode works without it)."
  read -r -p "Install Claude Code now with the official installer? [Y/n] " answer
  if [[ ! "$answer" =~ ^[Nn] ]]; then
    curl -fsSL https://claude.ai/install.sh | bash
    CLAUDE_NEEDS_LOGIN=1
  fi
fi

# 5. Stable signing identity, so the Accessibility permission survives updates
if ! security find-certificate -c "$SIGN_ID" >/dev/null 2>&1; then
  step "Creating the \"$SIGN_ID\" certificate in your login keychain"
  tmp="$(mktemp -d)"
  openssl req -x509 -newkey rsa:2048 -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 3650 -nodes \
    -subj "/CN=$SIGN_ID" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "basicConstraints=critical,CA:false" 2>/dev/null
  openssl pkcs12 -export -legacy -out "$tmp/roger.p12" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
    -name "$SIGN_ID" -passout pass:roger-tmp
  security import "$tmp/roger.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P roger-tmp -T /usr/bin/codesign
  rm -rf "$tmp"
fi

# 6. Build, install, register the Services menu items and start Roger
step "Building and installing Roger"
./build.sh install
pkill -x Roger 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Roger.app
/System/Library/CoreServices/pbs -update
open /Applications/Roger.app

# 7. The one thing only the user can do
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
step "Done. Roger is running: look for the dog in the bottom-right corner."
cat <<'EOF'

One last step, in the System Settings window that just opened (Accessibility):
  turn on Roger. If it is not in the list, click + and choose /Applications/Roger.app.
  You only need to do this once.

Then select text in any app and double-click the dog to fix it.
EOF
if [[ -n "${CLAUDE_NEEDS_LOGIN:-}" ]]; then
  printf "\nAlso run \033[1mclaude\033[0m once in Terminal to log in to Claude Code.\n"
fi
