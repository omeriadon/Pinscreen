#!/bin/sh
# Renders the demo pinscreen through the app's shader and renderer on the Mac, checks the camera matrix,
# and times frames. Doesn't touch the app. Usage: Checks/run-render-check.sh <output directory>
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
build="$(mktemp -d /tmp/pinscreen-checks.XXXXXX)"
xcrun swiftc -O -parse-as-library -swift-version 6 -default-isolation MainActor \
	"$root/Pinscreen/Core/Settings.swift" \
	"$root/Pinscreen/Core/BoardGradient.swift" \
	"$root/Pinscreen/Core/Canvas.swift" \
	"$root/Pinscreen/Core/PinField.swift" \
	"$root/Pinscreen/Core/Scene.swift" \
	"$root/Pinscreen/Core/DemoArt.swift" \
	"$root/Pinscreen/Core/Gallery.swift" \
	"$root/Pinscreen/Render/PinRenderer.swift" \
	"$root/Checks/RenderCheck.swift" \
	-o "$build/check"
"$build/check" "$root/Pinscreen/Render/Shaders.metal" "$1"
