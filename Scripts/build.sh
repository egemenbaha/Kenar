#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/build"
mkdir -p "$build/cache"
export MACOSX_DEPLOYMENT_TARGET=14.0
target="$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET}"
flags=(-target "$target" -swift-version 6 -module-cache-path "$build/cache" -I "$build" -I "$PWD/Sources/KenarDevice/include" -O -whole-module-optimization)
swiftc "${flags[@]}" -parse-as-library -module-name EdgeCore -emit-module -emit-module-path "$build/EdgeCore.swiftmodule" -emit-object Sources/EdgeCore/*.swift -o "$build/EdgeCore.o"
swiftc "${flags[@]}" "$build/EdgeCore.o" Tests/Checks/main.swift -o "$build/KenarChecks"
"$build/KenarChecks"
for suite in StackedChecks PointerChecks CornerChecks SettingsChecks WindowChecks DirectionalChecks FocusChecks RightEdgeChecks ScaleChecks ObjectChecks DirectChecks TimelineChecks; do
    swiftc "${flags[@]}" -parse-as-library "$build/EdgeCore.o" "Tests/$suite.swift" -o "$build/$suite"
    "$build/$suite"
done
swiftc "${flags[@]}" -parse-as-library "$build/EdgeCore.o" Sources/Kenar/HapticGate.swift Tests/HapticChecks.swift -o "$build/HapticChecks"
"$build/HapticChecks"
# Compile each adapter only with its test doubles. Refuse to run a test
# binary if its system control entry points survived optimization.
run_mock_suite() {
    local adapter="$1" suite="$2" forbidden="$3" imports
    swiftc "${flags[@]}" -parse-as-library "Sources/Kenar/$adapter.swift" "Tests/$suite.swift" -o "$build/$suite"
    imports="$(nm -u "$build/$suite")"
    if grep -Eq "$forbidden" <<< "$imports"; then
        echo "$suite must only use simulated devices or events" >&2
        exit 1
    fi
    "$build/$suite"
}
run_mock_suite CursorPin CursorPinChecks 'CGWarpMouseCursorPosition|CGAssociateMouseAndMouseCursorPosition|CGEventCreate'
run_mock_suite MediaKeys MediaChecks 'CGEventPost|CGPreflightPostEventAccess|OBJC_CLASS_.*NSEvent'
run_mock_suite Lighting LightingChecks 'dlopen|dlsym|NSClassFromString|KeyboardBrightnessClient|CBBlueLightClient'
run_mock_suite Microphone MicrophoneChecks 'AudioObject|AudioDevice|AudioUnit|AudioQueue'
run_mock_suite VolumeWriter VolumeWriterChecks 'AudioObject|AudioDevice|AudioUnit|AudioQueue'
run_mock_suite VolumeRoute VolumeRouteChecks 'AudioObject|AudioDevice|AudioUnit|AudioQueue'
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/ApplicationTarget.swift Tests/ApplicationChecks.swift -o "$build/ApplicationChecks"
"$build/ApplicationChecks"
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/{Shortcuts,ApplicationTarget,MediaKeys}.swift Tests/ShortcutChecks.swift "$build/EdgeCore.o" -o "$build/ShortcutChecks"
"$build/ShortcutChecks"
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/{Shortcuts,ApplicationTarget,MediaKeys,AppProfile}.swift Tests/ProfileChecks.swift "$build/EdgeCore.o" -o "$build/ProfileChecks"
"$build/ProfileChecks"
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/SystemKeys.swift Tests/KeyChecks.swift "$build/EdgeCore.o" -o "$build/KeyChecks"
imports="$(nm -u "$build/KeyChecks")"
if grep -Eq 'CGEventPost|CGEventCreate|CGPreflightPostEventAccess|AXIsProcessTrusted|NSWorkspace' <<< "$imports"; then
    echo "KeyChecks must only use simulated events" >&2
    exit 1
fi
"$build/KeyChecks"
clang -std=gnu11 -Wall -Werror -ISources/KenarDevice/include -framework CoreFoundation Tests/DeviceChecks.c -o "$build/DeviceChecks"
"$build/DeviceChecks"
clang -std=gnu11 -Wall -Werror -O2 -ISources/KenarDevice/include -c Sources/KenarDevice/KenarDevice.c -o "$build/device.o"
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/Typesetting.swift Tests/TypeChecks.swift -o "$build/TypeChecks"
"$build/TypeChecks"
swiftc "${flags[@]}" -parse-as-library Sources/Kenar/TimelineBridge.swift Tests/BridgeChecks.swift -o "$build/BridgeChecks"
"$build/BridgeChecks"
if command -v node >/dev/null 2>&1; then
    node --test Tests/TimelineWeb/*.js
else
    echo "Skipping browser tests (Node.js unavailable)"
fi
session_sources=()
for file in Sources/Kenar/*.swift; do
    if [[ "$file" != Sources/Kenar/main.swift ]]; then session_sources+=("$file"); fi
done
swiftc "${flags[@]}" -parse-as-library "${session_sources[@]}" Tests/SessionChecks.swift "$build/EdgeCore.o" "$build/device.o" -framework CoreFoundation -o "$build/SessionChecks"
"$build/SessionChecks"
if [[ "${1:-}" = test ]]; then exit 0; fi
swiftc "${flags[@]}" -module-name Kenar Sources/Kenar/*.swift "$build/EdgeCore.o" "$build/device.o" -framework CoreFoundation -o "$build/Kenar"
if [[ "${1:-}" = compile ]]; then exit 0; fi
app="$build/Kenar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$build/Kenar" "$app/Contents/MacOS/Kenar"
mkdir -p "$app/Contents/Resources/Fonts"
cp Resources/Fonts/*.otf Resources/Fonts/NOTICE.txt "$app/Contents/Resources/Fonts/"
cp Resources/Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources/Timeline"
cp Resources/Timeline/{manifest.json,video.js,worker.js} "$app/Contents/Resources/Timeline/"
cp Resources/SafariVideo.js "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
swiftc -module-cache-path "$build/cache" Scripts/Icon.swift -o "$build/icon"
"$build/icon" "$build/Kenar.iconset"
cp "$build/Kenar.icns" "$app/Contents/Resources/Kenar.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
# A recent SDK may silently use the build host OS unless -target is explicit.
minimum="$(otool -l "$app/Contents/MacOS/Kenar" | awk '/minos / {print $2}')"
test "$minimum" = "$MACOSX_DEPLOYMENT_TARGET" || { echo "Unexpected deployment target $minimum" >&2; exit 1; }
if otool -l "$app/Contents/MacOS/Kenar" | awk '/cmd LC_/ {cmd=$2} /name .*FoundationModels.framework/ && cmd != "LC_LOAD_WEAK_DYLIB" {bad=1} END {exit !bad}'; then
    echo "FoundationModels must be optional on older systems" >&2
    exit 1
fi
echo "$app"
