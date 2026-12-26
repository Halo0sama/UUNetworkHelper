#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
swiftc -swift-version 5 Settings.swift Services.swift Setup.swift Repair.swift Tests/Smoke.swift -o "$stage/test"
"$stage/test"
