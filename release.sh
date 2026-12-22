#!/bin/sh
# Builds LogoSwitch.app and publishes it as a GitHub release. Needs the GitHub CLI (gh), signed in.
# Usage: ./release.sh 1.0.1
set -e
cd "$(dirname "$0")"
VERSION=${1:?usage: ./release.sh <version>}

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
# Every release is signed with the same self-signed certificate, kept in the maintainer's keychain, so macOS
# sees each version as the same app and an update keeps the Accessibility permission.
# shortcut: if that key is lost, a new one works but every user re-grants the permission once.
IDENTITY="LogoSwitch Signing" ./build.sh
codesign -d -r- LogoSwitch.app 2>/dev/null | grep -q 'certificate leaf' || { echo "not signed with the release certificate" >&2; exit 1; }
rm -f LogoSwitch.zip
ditto -c -k --keepParent LogoSwitch.app LogoSwitch.zip

git commit -am "Release $VERSION" || true  # nothing to commit when the version was already set
git push
gh release create "v$VERSION" LogoSwitch.zip --title "LogoSwitch $VERSION" --generate-notes
