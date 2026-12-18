#!/bin/bash
set -eu
cd "$(dirname "$0")"
xcodegen generate
xcodebuild -scheme CuOS -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
cd build
rm -rf Payload CuOS.ipa
mkdir -p Payload
 ditto Build/Products/Release-iphoneos/CuOS.app Payload/CuOS.app
ditto -ck --keepParent Payload CuOS.ipa
unzip -t CuOS.ipa
