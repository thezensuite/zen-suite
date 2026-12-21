#!/bin/bash
set -euo pipefail
for file in "$1/Contents/MacOS/ZenSuite" "$1"/Contents/Frameworks/libZen*.dylib \
            "$1/Contents/Frameworks/Sparkle.framework/Sparkle"; do
    lipo "$file" -verify_arch arm64 x86_64
done
