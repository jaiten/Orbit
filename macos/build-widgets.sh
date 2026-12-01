#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
xcodegen generate --spec widgets.yml
xcodebuild -project OrbitMacWidgets.xcodeproj -scheme OrbitMacWidgets \
  -configuration Release -destination 'generic/platform=macOS' \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath .build/widgets build
