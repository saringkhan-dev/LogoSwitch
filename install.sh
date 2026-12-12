#!/bin/sh
# Installs or updates LogoSwitch from the latest GitHub release into /Applications.
# The app's own "Install Update" menu item runs this same script.
set -e

# Everything happens inside main, called on the last line: a copy of this script cut off mid-download
# (it is usually piped from curl straight into sh) then runs nothing instead of half of it.
main() {
    REPO="saringkhan-dev/LogoSwitch"
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT

    echo "Downloading LogoSwitch..."
    curl -fsSL "https://github.com/$REPO/releases/latest/download/LogoSwitch.zip" -o "$TMP/LogoSwitch.zip"
    ditto -x -k "$TMP/LogoSwitch.zip" "$TMP"
    [ -d "$TMP/LogoSwitch.app" ] || { echo "The download did not contain LogoSwitch.app" >&2; exit 1; }
    # Catches a corrupt or truncated download before the installed copy is touched.
    codesign --verify "$TMP/LogoSwitch.app"

    pkill -x LogoSwitch 2>/dev/null || true
    rm -rf /Applications/LogoSwitch.app
    mv "$TMP/LogoSwitch.app" /Applications/
    open /Applications/LogoSwitch.app
    echo "LogoSwitch is installed. Look for the Apple logo in the menu bar."
}
main
