#!/bin/bash
# Run in a checked-out app repo: generate the Xcode project / install pods when the repo needs that first.
set -euo pipefail
if [ -f project.yml ] && ! ls *.xcodeproj >/dev/null 2>&1; then command -v xcodegen >/dev/null || brew install -q xcodegen; xcodegen generate; fi
if [ -f Project.swift ] && ! ls *.xcodeproj >/dev/null 2>&1; then command -v tuist >/dev/null || brew install -q tuist; tuist generate --no-open; fi
if [ -f Podfile ] && [ ! -d Pods ]; then pod install; fi
