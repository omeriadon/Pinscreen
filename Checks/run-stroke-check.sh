#!/bin/sh
# Brush correctness and speed, on the Mac, without touching the app.
# Usage: Checks/run-stroke-check.sh [-O|-Onone] [old-format fixtures, default Checks/Fixtures]   (-Onone times a Debug-like build)
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
build="$(mktemp -d /tmp/pinscreen-strokes.XXXXXX)"
xcrun swiftc "${1:--O}" -parse-as-library -swift-version 6 -default-isolation MainActor \
	"$root/Pinscreen/Core/Settings.swift" \
	"$root/Pinscreen/Core/BoardGradient.swift" \
	"$root/Pinscreen/Core/Canvas.swift" \
	"$root/Pinscreen/Core/PinField.swift" \
	"$root/Pinscreen/Core/Scene.swift" \
	"$root/Pinscreen/Core/PhotoImport.swift" \
	"$root/Checks/StrokeCheck.swift" \
	-o "$build/check"
"$build/check" "${2:-$root/Checks/Fixtures}"
