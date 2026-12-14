#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "${CACHE:-$PWD/.cache}" -parse-as-library Tests/Test.swift Language.swift Catalog.swift Harness.swift Audio.swift Attribution.swift Live.swift Presets.swift Stream.swift Summary.swift Tap.swift Vault.swift -o .build/tests
.build/tests
