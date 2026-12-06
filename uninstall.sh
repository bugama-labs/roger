#!/bin/bash
# Removes Roger from this Mac. Run it from a checkout (./uninstall.sh) or without one:
#   bash <(gh api repos/yevgeniyo-ps/roger/contents/uninstall.sh -H "Accept: application/vnd.github.raw")
set -euo pipefail

BUNDLE_ID="com.yevgeniy.roger"
SIGN_ID="Roger Local Signing"
APP="/Applications/Roger.app"
SOURCE="${ROGER_DIR:-$HOME/code/roger}"

step() { printf "\n\033[1m==> %s\033[0m\n" "$*"; }
ask() { local answer; read -r -p "$1 [y/N] " answer; [[ "$answer" =~ ^[Yy] ]]; }

step "Quitting Roger"
pkill -x Roger 2>/dev/null || true

step "Removing $APP"
if [[ -d "$APP" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" || true
  rm -rf "$APP"
fi
/System/Library/CoreServices/pbs -update || true

step "Removing Roger's Accessibility permission"
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

step "Removing settings, browser connection files and logs"
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
for browser in "Google/Chrome" "Google/Chrome Beta" "Chromium" "BraveSoftware/Brave-Browser" "Arc/User Data"; do
  rm -f "$HOME/Library/Application Support/$browser/NativeMessagingHosts/$BUNDLE_ID.json"
done
rm -f "$HOME/Library/Logs/Roger.log"

if security find-certificate -c "$SIGN_ID" >/dev/null 2>&1 && ask "Delete the \"$SIGN_ID\" certificate from your login keychain?"; then
  security delete-identity -c "$SIGN_ID" >/dev/null 2>&1 \
    || security delete-certificate -c "$SIGN_ID" >/dev/null 2>&1 || true
  echo "Deleted."
fi

if [[ -d "$SOURCE/.git" ]] && ask "Delete the source folder $SOURCE?"; then
  rm -rf "$SOURCE"
  echo "Deleted."
fi

step "Roger is uninstalled."
cat <<'EOF'

If you loaded the Chrome extension, remove it at chrome://extensions (Roger card → Remove).
EOF
