#!/usr/bin/env bash
# Run from the SDK root, in either the standalone or product repository.
set -euo pipefail

if [[ $# != 2 ]]; then
  echo "Usage: bash tool/export_sdk.sh <commit-or-tag> <output.tar>" >&2
  exit 2
fi

commit=$(git rev-parse --verify "$1^{commit}")
prefix=$(git rev-parse --show-prefix)
root=$(git rev-parse --show-toplevel)
tree="$commit${prefix:+:${prefix%/}}"
files=$(git -C "$root" ls-tree -r --name-only "$tree")

for file in AGENTS.md README.md CHANGELOG.md LICENSE \
    dart/pubspec.yaml apps/pubspec.yaml flutter_ble/pubspec.yaml \
    flutter_usb/pubspec.yaml instrument_inputs/pubspec.yaml flutter_app_widgets/pubspec.yaml \
    flutter_ble/example/lib/main.dart flutter_ble/example/lib/cv_probe.dart \
    flutter_usb/android/build.gradle.kts flutter_usb/darwin/fmlink_usb/Package.swift \
    flutter_usb/windows/CMakeLists.txt instrument_inputs/ios/fmlink_instrument_inputs/Package.swift \
    instrument_inputs/android/build.gradle.kts flutter_app_widgets/assets/previews/life.webp \
    protocol/schema/control_v1.json protocol/test_vectors/control_v1.json \
    protocol/test_vectors/ble_control_v1.json tool/prepare_probe.py; do
  if ! grep -Fxq "$file" <<< "$files"; then
    echo "SDK source is missing $file in $1" >&2
    exit 1
  fi
done

if grep -E '(^|/)(\.gradle|\.dart_tool|\.vscode|\.idea|build|\.build|ephemeral)(/|$)|(^|/)(local\.properties|\.DS_Store)$|^flutter_ble/example/(android|ios|macos|windows)/' <<< "$files"; then
  echo "Remove generated or local files from the release source." >&2
  exit 1
fi

git -C "$root" archive --format=tar "$tree" > "$2"
