#!/usr/bin/env bash
# Shared by CI and TestFlight on GitHub's xcode-27 runner.
set -euo pipefail

version=27.2
export DEVELOPER_DIR="/Applications/Xcode_${version}.app/Contents/Developer"
if [[ ! -d "$DEVELOPER_DIR" ]]; then
    echo "::error::Missing pinned Xcode $version on this runner."
    ls -d /Applications/Xcode*.app || true
    exit 1
fi

xcode="$(xcodebuild -version)"
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
printf '%s\niPhoneOS SDK %s\n' "$xcode" "$sdk"
if [[ "${xcode%%$'\n'*}" != "Xcode $version" || "$sdk" != "$version" ]]; then
    echo "::error::Expected Xcode $version and iPhoneOS SDK $version."
    exit 1
fi
echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
echo "IOS_SIMULATOR_OS=$sdk" >> "$GITHUB_ENV"
