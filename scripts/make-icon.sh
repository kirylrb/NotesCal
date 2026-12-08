#!/usr/bin/env bash
# Rebuilds Resources/AppIcon.icns from Resources/AppIcon.png (512×512, square
# artwork). Run it after changing the PNG: ./scripts/make-icon.sh
#
# Two things keep macOS 26+ from shrinking the icon into a gray rounded square
# (what it does to icons it doesn't recognize as the app-icon shape):
# - the artwork is cut to the standard app-icon shape, a rounded square of
#   824/1024 of the canvas with a transparent margin;
# - there are no 16 and 32 px images. macOS doesn't recognize the shape in
#   them, so Finder's list view and other small places drew the gray square;
#   without them it scales down the larger, recognized images instead.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/shape.swift" <<'SWIFT'
import AppKit
let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
let px = 512
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
ctx.imageInterpolation = .high
NSGraphicsContext.current = ctx
let side = CGFloat(px) * 824 / 1024
let rect = NSRect(x: (CGFloat(px) - side) / 2, y: (CGFloat(px) - side) / 2, width: side, height: side)
NSBezierPath(roundedRect: rect, xRadius: side * 0.2237, yRadius: side * 0.2237).addClip()
src.draw(in: rect)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
SWIFT

swiftc -o "$WORK/shape" "$WORK/shape.swift" 2>&1 | grep -v "search path" || true
"$WORK/shape" Resources/AppIcon.png "$WORK/shaped.png"

ICONSET="$WORK/AppIcon.iconset"
mkdir "$ICONSET"
for spec in 128:icon_128x128 256:icon_128x128@2x 256:icon_256x256 512:icon_256x256@2x 512:icon_512x512; do
    size="${spec%%:*}"
    sips -z "$size" "$size" "$WORK/shaped.png" --out "$ICONSET/${spec#*:}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
