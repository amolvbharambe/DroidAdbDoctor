#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${ROOT_DIR}/.." && pwd)"
PUBLIC_ROOT="$(cd "${REPO_DIR}/.." && pwd)"
OUT_BASE="${PUBLIC_ROOT}/_local_builds/DroidAdbDoctor/macos"

SRC_DIR="${ROOT_DIR}/src"
BUILD_CACHE="${OUT_BASE}/.build_cache"
APP_DISPLAY_NAME="DroidAdbDoctor"
EXEC_NAME="DroidAdbDoctor"
APP_BUNDLE="${OUT_BASE}/${APP_DISPLAY_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
VERSION_FILE="${ROOT_DIR}/VERSION"

mkdir -p "$BUILD_CACHE" "$MACOS_DIR" "$RESOURCES_DIR"

if [ -f "$VERSION_FILE" ]; then
    VERSION_NAME="$(sed -n '1p' "$VERSION_FILE" | tr -d '[:space:]')"
    BUILD_NUM="$(sed -n '2p' "$VERSION_FILE" | tr -d '[:space:]')"
    VERSION_NAME="${VERSION_NAME:-1.0.0}"
    BUILD_NUM="${BUILD_NUM:-0}"
else
    VERSION_NAME="1.0.0"
    BUILD_NUM="0"
fi
NEXT_BUILD=$((BUILD_NUM + 1))
printf "%s\n%s\n" "$VERSION_NAME" "$NEXT_BUILD" > "$VERSION_FILE"
DMG_NAME="${EXEC_NAME}_v${VERSION_NAME}_Build${NEXT_BUILD}.dmg"
DMG_PATH="${OUT_BASE}/${DMG_NAME}"

echo "============================================================"
echo "  Building ${APP_DISPLAY_NAME}.app v${VERSION_NAME} (Build ${NEXT_BUILD})"
echo "============================================================"

ICONSET_DIR="${BUILD_CACHE}/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

cat << 'EOF' > "${BUILD_CACHE}/make_icon.swift"
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let cardRect = rect.insetBy(dx: CGFloat(px) * 0.08, dy: CGFloat(px) * 0.08)
    let path = NSBezierPath(roundedRect: cardRect, xRadius: CGFloat(px) * 0.22, yRadius: CGFloat(px) * 0.22)
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.06, green: 0.55, blue: 0.45, alpha: 1.0),
        NSColor(calibratedRed: 0.05, green: 0.18, blue: 0.30, alpha: 1.0)
    ])!
    grad.draw(in: path, angle: -45)

    let shieldW = cardRect.width * 0.52
    let shieldH = cardRect.height * 0.58
    let shieldRect = NSRect(x: cardRect.midX - shieldW / 2, y: cardRect.midY - shieldH / 2, width: shieldW, height: shieldH)
    NSColor.white.withAlphaComponent(0.92).setFill()
    NSBezierPath(roundedRect: shieldRect, xRadius: CGFloat(px) * 0.10, yRadius: CGFloat(px) * 0.10).fill()

    let dot = NSRect(x: cardRect.midX - shieldW * 0.16, y: cardRect.midY - shieldW * 0.16, width: shieldW * 0.32, height: shieldW * 0.32)
    NSColor(calibratedRed: 0.13, green: 0.72, blue: 0.38, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: dot).fill()

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
EOF

swift -module-cache-path "$BUILD_CACHE" "${BUILD_CACHE}/make_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns"

SWIFT_FILES=(
    "${SRC_DIR}/Models.swift"
    "${SRC_DIR}/HelpCatalog.swift"
    "${SRC_DIR}/HelpComponents.swift"
    "${SRC_DIR}/AdbRunner.swift"
    "${SRC_DIR}/NotificationService.swift"
    "${SRC_DIR}/AppViewModel.swift"
    "${SRC_DIR}/Views_Main.swift"
    "${SRC_DIR}/DroidAdbDoctorApp.swift"
)

SWIFT_EXTRA_FLAGS=()
if ! echo 'import SwiftUI; struct _Probe: View { @State var v = 0; var body: some View { EmptyView() } }' | swiftc -typecheck -module-cache-path "$BUILD_CACHE" - &>/dev/null; then
    SWIFT_EXTRA_FLAGS=("-disable-sandbox")
fi

echo "[*] Compiling arm64 slice..."
swiftc -O ${SWIFT_EXTRA_FLAGS[@]+"${SWIFT_EXTRA_FLAGS[@]}"} -module-cache-path "$BUILD_CACHE" \
    -target arm64-apple-macosx13.0 "${SWIFT_FILES[@]}" -o "${BUILD_CACHE}/${EXEC_NAME}_arm64"

echo "[*] Compiling x86_64 slice..."
swiftc -O ${SWIFT_EXTRA_FLAGS[@]+"${SWIFT_EXTRA_FLAGS[@]}"} -module-cache-path "$BUILD_CACHE" \
    -target x86_64-apple-macosx13.0 "${SWIFT_FILES[@]}" -o "${BUILD_CACHE}/${EXEC_NAME}_x86_64"

echo "[*] Creating universal binary via lipo..."
rm -f "${MACOS_DIR}/${EXEC_NAME}"
lipo -create -output "${MACOS_DIR}/${EXEC_NAME}" "${BUILD_CACHE}/${EXEC_NAME}_arm64" "${BUILD_CACHE}/${EXEC_NAME}_x86_64"
chmod +x "${MACOS_DIR}/${EXEC_NAME}"

if [ -f "${REPO_DIR}/dad.sh" ]; then
    cp -f "${REPO_DIR}/dad.sh" "${RESOURCES_DIR}/dad.sh"
    chmod +x "${RESOURCES_DIR}/dad.sh"
fi

cat << EOF > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>${EXEC_NAME}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.droidadbdoctor.macos</string>
    <key>CFBundleName</key><string>${APP_DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION_NAME}</string>
    <key>CFBundleVersion</key><string>${NEXT_BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

echo "[*] Signing ${APP_DISPLAY_NAME}.app..."
codesign --force --deep --sign - "$APP_BUNDLE"

DMG_STAGING="${BUILD_CACHE}/dmg_staging"
rm -rf "$DMG_STAGING" "$OUT_BASE/${EXEC_NAME}"_v*.dmg
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "${DMG_STAGING}/Applications"

echo "[*] Packaging ${DMG_NAME}..."
hdiutil create -volname "$APP_DISPLAY_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH"

echo ""
echo "[+] macOS Build Complete: ${APP_BUNDLE}"
echo "[+] DMG Package:          ${DMG_PATH}"
echo "[+] Version:              v${VERSION_NAME} (Build ${NEXT_BUILD})"
file "${MACOS_DIR}/${EXEC_NAME}"
