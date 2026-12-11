#!/bin/sh
# Builds LogoSwitch.app next to this script. Needs the Xcode Command Line Tools (xcode-select --install).
set -e
cd "$(dirname "$0")"
rm -rf LogoSwitch.app
mkdir -p LogoSwitch.app/Contents/MacOS LogoSwitch.app/Contents/Resources
cp Info.plist LogoSwitch.app/Contents/
cp AppIcon.icns LogoSwitch.app/Contents/Resources/
swiftc -O -target arm64-apple-macos14.0 main.swift -o LogoSwitch.app/Contents/MacOS/LogoSwitch
codesign --force --sign - LogoSwitch.app
