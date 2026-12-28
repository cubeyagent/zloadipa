#!/bin/bash
set -euxo pipefail
find ZLoadIPA -type f | sort
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen generate
# fetch the open-source SideSign package (GrandSlam + signing) and friends
xcodebuild -project ZLoadIPA.xcodeproj -scheme ZLoadIPA -resolvePackageDependencies
xcodebuild -project ZLoadIPA.xcodeproj -scheme ZLoadIPA -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -1)
test -n "$APP"
rm -rf Payload ZLoadIPA.ipa
mkdir Payload
cp -R "$APP" Payload/
zip -qry ZLoadIPA.ipa Payload
ls -lh ZLoadIPA.ipa
unzip -l ZLoadIPA.ipa | head -40
# verify the core feature strings are really in the packaged binary
BIN=$(find Payload -type f -name ZLoadIPA | head -1)
test -n "$BIN"
strings "$BIN" | grep -i "mac-ani.jkcoxson.com"
strings "$BIN" | grep -i "Sign in with GrandSlam"
strings "$BIN" | grep -i "X-Apple-Client-App-Name"
strings "$BIN" | grep -i "gsa.apple.com"
