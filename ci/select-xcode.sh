#!/bin/bash
# Selects the newest stable Xcode installed on the runner and checks it is at
# least the version BePresent needs (the iOS 26.4 SDK).
set -euo pipefail
MIN_VERSION="${MIN_XCODE_VERSION:-26.4}"

best=""
best_version=""
ls -d /Applications/Xcode*.app || true
for app in /Applications/Xcode_*.app; do
  name="$(basename "$app" .app)"
  version="${name#Xcode_}"
  # Skip betas and release candidates.
  [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || continue
  if [ -z "$best_version" ] || [ "$(printf '%s\n%s\n' "$best_version" "$version" | sort -V | tail -1)" = "$version" ]; then
    best="$app"
    best_version="$version"
  fi
done

if [ -z "$best" ]; then
  echo "::error::No Xcode found in /Applications on this runner."
  exit 1
fi
if [ "$(printf '%s\n%s\n' "$MIN_VERSION" "$best_version" | sort -V | head -1)" != "$MIN_VERSION" ]; then
  echo "::error::Newest Xcode on this runner is $best_version, but BePresent needs $MIN_VERSION or later."
  exit 1
fi

sudo xcode-select -s "$best/Contents/Developer"
xcodebuild -version
