#!/bin/sh
# Builds LogoSwitch.app and publishes it as a GitHub release. Needs the GitHub CLI (gh), signed in.
# Usage: ./release.sh 1.0.1
set -e
cd "$(dirname "$0")"
VERSION=${1:?usage: ./release.sh <version>}

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
./build.sh
rm -f LogoSwitch.zip
ditto -c -k --keepParent LogoSwitch.app LogoSwitch.zip

git commit -am "Release $VERSION" || true  # nothing to commit when the version was already set
git push
gh release create "v$VERSION" LogoSwitch.zip --title "LogoSwitch $VERSION" --generate-notes
