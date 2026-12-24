#!/bin/bash
# Builds "NDI Capture.app" natively for this Mac (arm64 on Apple Silicon).
# Needs only the Command Line Tools (xcode-select --install), not full Xcode.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Нужны Command Line Tools. Запусти:  xcode-select --install"
    exit 1
fi

APP="build/NDI Capture.app"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos14.0"
SYPHON_DIR="vendor/Syphon"
SYPHON_COMMIT="f4761677a45b8034a3c2069ec0f3d2553da81fba"

rm -rf build
mkdir -p build/obj build/syphon "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"

# ---------- Syphon (optional, built from source — OpenGL server only) ----------
SYPHON_OK=0
if [ ! -f "$SYPHON_DIR/SyphonOpenGLServer.h" ]; then
    echo "→ Скачиваю Syphon…"
    rm -rf "$SYPHON_DIR"; mkdir -p "$SYPHON_DIR"
    if git -C "$SYPHON_DIR" init -q && \
       git -C "$SYPHON_DIR" fetch -q --depth 1 https://github.com/Syphon/Syphon-Framework.git "$SYPHON_COMMIT" && \
       git -C "$SYPHON_DIR" checkout -q FETCH_HEAD; then :; else
        echo "⚠️  Не удалось скачать Syphon (нет интернета?) — соберу без Syphon."
    fi
fi
if [ -f "$SYPHON_DIR/SyphonOpenGLServer.h" ]; then
    echo "→ Сборка Syphon…"
    SYPHON_OK=1
    mkdir -p build/include/Syphon
    cp "$SYPHON_DIR"/*.h build/include/Syphon/   # for <Syphon/...> style includes
    for f in "$SYPHON_DIR"/*.m "$SYPHON_DIR"/*.c; do
        base="$(basename "$f")"
        case "$base" in
            SyphonMetal*|SyphonServerRendererMetal*) continue ;;
        esac
        if ! xcrun clang -c -O2 -target "$TARGET" -fobjc-arc -w \
                -DSYPHON_CORE_SHARE -DGL_SILENCE_DEPRECATION \
                -include "$SYPHON_DIR/Syphon_Prefix.pch" -I "$SYPHON_DIR" -I build/include \
                "$f" -o "build/syphon/${base%.*}.o" 2>build/syphon_error.log; then
            echo "⚠️  Syphon не собрался ($base) — продолжаю без Syphon. Подробности: build/syphon_error.log"
            SYPHON_OK=0
            break
        fi
    done
fi

if [ "$SYPHON_OK" = 1 ] && ! xcrun clang -c -O2 -target "$TARGET" -fobjc-arc -DGL_SILENCE_DEPRECATION \
        -I "$SYPHON_DIR" -I build/include -I Sources Sources/syphon_bridge.m -o build/obj/syphon_bridge.o \
        2>build/syphon_error.log; then
    echo "⚠️  Мост Syphon не собрался — продолжаю без Syphon. Подробности: build/syphon_error.log"
    SYPHON_OK=0
fi

if [ "$SYPHON_OK" = 1 ]; then
    SYPHON_OBJS=(build/syphon/*.o build/obj/syphon_bridge.o)
    echo "→ Syphon: включён"
else
    xcrun clang -c -O2 -target "$TARGET" -I Sources Sources/syphon_stub.c -o build/obj/syphon_stub.o
    SYPHON_OBJS=(build/obj/syphon_stub.o)
    echo "→ Syphon: выключен (только NDI)"
fi

xcrun clang -c -O2 -target "$TARGET" Sources/ndi_loader.c -o build/obj/ndi_loader.o
xcrun clang -c -O2 -target "$TARGET" -fobjc-arc -I Sources Sources/vdisplay_bridge.m -o build/obj/vdisplay_bridge.o

# ---------- Toolchain probe ----------
# Some Macs have a half-updated Command Line Tools (SDK built by a different Swift build than the
# compiler, duplicate SwiftBridging module map). Try every toolchain × SDK on a tiny test file
# and use the first combination that works. Nothing on the system is changed.
echo "→ Диагностика компилятора…"
{
  echo "--- xcode-select: $(xcode-select -p 2>&1)"
  echo "--- swiftc: $(xcrun swiftc -version 2>&1 | head -1)"
  echo "--- SDKs in CLT:"; ls -1 /Library/Developer/CommandLineTools/SDKs 2>&1
  echo "--- Xcode apps:"; ls -1d /Applications/Xcode*.app 2>/dev/null || echo "(нет)"
} | sed 's/^/   /'

mkdir -p build/probe build/ModuleCache
cat > build/probe/t.swift <<'SWIFT'
import Foundation
import AppKit
import SwiftUI
import ScreenCaptureKit
@main struct P { static func main() { print(SCStreamConfiguration().width) } }
SWIFT

make_overlay() {   # $1 = toolchain usr dir; hides a duplicate SwiftBridging module map if present
    local inc="$1/include/swift"
    if [ -f "$inc/module.modulemap" ] && [ -f "$inc/bridging.modulemap" ] && \
       grep -q "module SwiftBridging" "$inc/module.modulemap" 2>/dev/null && \
       grep -q "module SwiftBridging" "$inc/bridging.modulemap" 2>/dev/null; then
        : > "$PWD/build/empty.modulemap"
        cat > "$PWD/build/clt-overlay.yaml" <<YAML
{ 'version': 0, 'case-sensitive': 'false', 'roots': [ { 'name': '$inc', 'type': 'directory',
  'contents': [ { 'name': 'module.modulemap', 'type': 'file', 'external-contents': '$PWD/build/empty.modulemap' } ] } ] }
YAML
        echo "-vfsoverlay $PWD/build/clt-overlay.yaml -Xcc -ivfsoverlay -Xcc $PWD/build/clt-overlay.yaml"
    fi
}

DEV_DIRS=()
for x in /Applications/Xcode*.app/Contents/Developer; do [ -d "$x" ] && DEV_DIRS+=("$x"); done
DEV_DIRS+=("/Library/Developer/CommandLineTools")

SWIFTC=""; SDK=""; OVERLAY_FLAGS=""
for dev in "${DEV_DIRS[@]}"; do
    sc="$dev/usr/bin/swiftc"
    [ -x "$sc" ] || sc="$dev/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    [ -x "$sc" ] || continue
    usr="$(dirname "$(dirname "$sc")")"
    sdks=()
    for s in "$dev"/SDKs/MacOSX*.sdk "$dev"/Platforms/MacOSX.platform/Developer/SDKs/MacOSX*.sdk; do
        [ -d "$s" ] && sdks+=("$s")
    done
    for ov in "with-overlay" "plain"; do
        flags=""
        [ "$ov" = "with-overlay" ] && flags="$(make_overlay "$usr")"
        [ "$ov" = "with-overlay" ] && [ -z "$flags" ] && continue
        # newest SDK first
        for sdk in $(printf '%s\n' ${sdks[@]+"${sdks[@]}"} | sort -r); do
            rm -rf build/ModuleCache/*
            if "$sc" -parse-as-library -target "$TARGET" -sdk "$sdk" -module-cache-path build/ModuleCache \
                   $flags build/probe/t.swift -o build/probe/t >build/probe/last.log 2>&1; then
                SWIFTC="$sc"; SDK="$sdk"; OVERLAY_FLAGS="$flags"
                echo "   ✓ работает: $(basename "$dev") · $(basename "$sdk") · $ov"
                break 3
            else
                echo "   ✗ $(basename "$dev") · $(basename "$sdk") · $ov: $(grep -m1 'error:' build/probe/last.log | cut -c1-160)"
            fi
        done
    done
done

if [ -z "$SWIFTC" ]; then
    echo ""
    echo "❌ Ни одна связка компилятор+SDK не работает: Command Line Tools повреждены."
    echo "   Починка (один раз, попросит пароль):"
    echo "     sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install"
    echo "   После установки снова запусти build.command."
    exit 1
fi
CLANG="$(dirname "$SWIFTC")/clang"; [ -x "$CLANG" ] || CLANG="xcrun clang"

# ---------- App ----------
echo "→ Компиляция приложения под ${ARCH}…"
rm -rf build/ModuleCache/*
"$SWIFTC" -O -swift-version 5 -parse-as-library -target "$TARGET" -sdk "$SDK" \
    -module-cache-path build/ModuleCache $OVERLAY_FLAGS \
    -import-objc-header Sources/Bridging.h -I Sources \
    Sources/*.swift build/obj/ndi_loader.o build/obj/vdisplay_bridge.o "${SYPHON_OBJS[@]}" \
    -framework ScreenCaptureKit -framework CoreMedia -framework CoreVideo \
    -framework AVFoundation -framework AppKit -framework SwiftUI -framework Accelerate \
    -framework Network -framework CryptoKit -framework Carbon -framework SystemConfiguration \
    -framework OpenGL -framework IOSurface -framework Metal -framework Cocoa \
    -o "$APP/Contents/MacOS/NDICapture"

cp Resources/Info.plist "$APP/Contents/Info.plist"

# ---------- Version: VERSION file (bumped by hand on new features) + auto build number ----------
APP_VERSION="$(tr -d ' \n\r' < VERSION 2>/dev/null || true)"; [ -n "$APP_VERSION" ] || APP_VERSION="1.0"
BUILD_NUM=$(( $(cat .build_number 2>/dev/null || echo 0) + 1 ))
echo "$BUILD_NUM" > .build_number
BUILD_DATE="$(date '+%d.%m.%Y')"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" \
                        -c "Set :CFBundleVersion $BUILD_NUM" \
                        -c "Add :NDIBuildDate string $BUILD_DATE" "$APP/Contents/Info.plist"
echo "→ Версия $APP_VERSION, сборка $BUILD_NUM ($BUILD_DATE)"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Bundle the NDI runtime so the app is self-contained.
for p in "${NDI_RUNTIME_DIR_V6:-/nonexistent}/libndi.dylib" \
         "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib" \
         "/usr/local/lib/libndi.dylib"; do
    if [ -f "$p" ]; then
        cp "$p" "$APP/Contents/Frameworks/libndi.dylib"
        echo "→ NDI встроен из: $p"
        break
    fi
done
[ -f "$APP/Contents/Frameworks/libndi.dylib" ] || \
    echo "⚠️  libndi.dylib не найден — установи NDI SDK for Apple (см. README). Syphon будет работать и без него."

SIGN_ID="NDI Capture Signing"
if security find-certificate -c "$SIGN_ID" >/dev/null 2>&1 && \
   codesign --force --deep --sign "$SIGN_ID" "$APP" 2>/dev/null; then
    echo "🔏 Підписано постійним сертифікатом «${SIGN_ID}» — дозвіл на запис екрана збережеться після оновлень"
else
    codesign --force --deep --sign - "$APP"
    echo "⚠️  Підпис ad-hoc (запусти setup_signing.command один раз, щоб macOS не скидала дозвіл після оновлень)"
fi
touch "$APP"   # refresh the Finder icon cache
echo "✅ Готово: $APP"
echo "   Установить:  cp -R \"$APP\" /Applications/"
