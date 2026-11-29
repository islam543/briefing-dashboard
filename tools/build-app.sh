#!/bin/zsh
# Builds dist/app/Briefing Dashboard.app, the Dock app (docs/contract.md sections 23 and 24).
# Dev Mac only: needs swiftc (Xcode or the Command Line Tools). His Mac gets the built app in the package.
# Universal (arm64 and x86_64), macOS 12 or later, ad hoc signed, icon drawn here, version from app/VERSION.
# It opens update files (.bdupdate): document type com.briefingdashboard.update, role Viewer, rank Owner.
# Usage: zsh tools/build-app.sh [--out DIR]   (default DIR: dist/app; tests build into a temp folder)
emulate -L zsh
setopt err_exit pipe_fail

BUNDLE_ID=com.briefingdashboard.app
UPDATE_TYPE=com.briefingdashboard.update
NAME="Briefing Dashboard"
EXE=BriefingDashboard
MIN_MACOS=12.0
ARCHS=(arm64 x86_64)

REPO=${0:A:h:h}
[[ -f $REPO/app/VERSION ]] || { print -u2 "build-app: app/VERSION is missing"; exit 1; }
VERSION=$(<$REPO/app/VERSION)
[[ $VERSION =~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' ]] || { print -u2 "build-app: app/VERSION must be one line like 1.2.0"; exit 1; }
SRC=$REPO/mac/BriefingDashboard.swift
OUT=$REPO/dist/app
while (( $# )); do
  case $1 in
    --out) (( $# >= 2 )) && [[ -n $2 ]] || { print -u2 "build-app: --out needs a folder"; exit 1; }; OUT=$2; shift ;;
    *) print -u2 "build-app: unknown option $1"; exit 1 ;;
  esac
  shift
done
OUT=${OUT:a}

[[ -f $SRC ]] || { print -u2 "build-app: $SRC is missing"; exit 1; }
# Always through xcrun: it gives the linker the SDK version (the toolchain's swiftc called directly
# records SDK 12.0, which makes macOS treat the app as an old one).
xcrun --sdk macosx --find swiftc >/dev/null 2>&1 || {
  print -u2 "build-app: swiftc not found. Install the Command Line Tools: xcode-select --install"; exit 1; }
SWIFTC=(xcrun --sdk macosx swiftc)
SDK=$(xcrun --sdk macosx --show-sdk-path)

WORK=$(mktemp -d "${TMPDIR:-/tmp}/briefing-build.XXXXXX")
trap 'rm -rf -- $WORK' EXIT
APP="$WORK/$NAME.app"
mkdir -p -- $APP/Contents/MacOS $APP/Contents/Resources

# 1. The program, one slice per architecture, joined into one file.
slices=()
for arch in $ARCHS; do
  $SWIFTC -O -swift-version 5 -sdk $SDK -target $arch-apple-macos$MIN_MACOS \
    -framework AppKit -framework WebKit -o $WORK/$EXE-$arch $SRC
  slices+=($WORK/$EXE-$arch)
done
lipo -create $slices -output $APP/Contents/MacOS/$EXE
chmod 755 $APP/Contents/MacOS/$EXE

# 2. Info.plist and PkgInfo.
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>$NAME Update</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>$UPDATE_TYPE</string></array>
      <key>CFBundleTypeExtensions</key><array><string>bdupdate</string></array>
    </dict>
  </array>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>$UPDATE_TYPE</string>
      <key>UTTypeDescription</key><string>$NAME Update</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>bdupdate</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
PLIST
plutil -lint -s $APP/Contents/Info.plist
print -rn -- "APPL????" > $APP/Contents/PkgInfo

# 3. Icon: a plain white rounded tile with the letter B in the page's text colour (#1f1f1d).
cat > $WORK/icon.swift <<'SWIFT'
import AppKit
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
let shadow = NSShadow()
shadow.shadowColor = NSColor(white: 0, alpha: 0.25)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.white.setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()
NSColor(srgbRed: 0xe4 / 255.0, green: 0xe3 / 255.0, blue: 0xdf / 255.0, alpha: 1).setStroke()
tile.lineWidth = 4
tile.stroke()
let font = NSFont.systemFont(ofSize: 600, weight: .semibold)
let ink = NSColor(srgbRed: 0x1f / 255.0, green: 0x1f / 255.0, blue: 0x1d / 255.0, alpha: 1)
let letter = NSAttributedString(string: "B", attributes: [.font: font, .foregroundColor: ink])
let baseline = 512 - font.capHeight / 2
letter.draw(at: NSPoint(x: 512 - letter.size().width / 2, y: baseline + font.descender))
NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT
$SWIFTC -swift-version 5 -sdk $SDK -o $WORK/make-icon $WORK/icon.swift
$WORK/make-icon $WORK/icon.png
ICONSET=$WORK/AppIcon.iconset
mkdir -p -- $ICONSET
for s in 16 32 128 256 512; do
  sips -z $s $s $WORK/icon.png --out $ICONSET/icon_${s}x${s}.png >/dev/null
  sips -z $(( s * 2 )) $(( s * 2 )) $WORK/icon.png --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o $APP/Contents/Resources/AppIcon.icns

# 4. Ad hoc signature (no Apple ID), checked.
sign_out=$(codesign --force --sign - --timestamp=none $APP 2>&1) || { print -u2 -r -- $sign_out; exit 1; }
codesign --verify --strict $APP

# 5. Swap it in.
mkdir -p -- $OUT
rm -rf -- "$OUT/$NAME.app"
mv -- $APP "$OUT/$NAME.app"
print -r -- "Built $OUT/$NAME.app (version $VERSION, $(lipo -archs "$OUT/$NAME.app/Contents/MacOS/$EXE"))"
