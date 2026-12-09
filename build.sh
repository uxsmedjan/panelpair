#!/bin/sh
# Builds build/Panelpair.app from the Swift package and signs it ad hoc.
# With --install, also replaces /Applications/Panelpair.app and restarts the app.
set -eu
cd "$(dirname "$0")"

install=false
case "${1:-}" in
    --install) install=true ;;
    "") ;;
    *)
        echo "usage: ./build.sh [--install]" >&2
        exit 2
        ;;
esac

swift build -c release
binary="$(swift build -c release --show-bin-path)/Panelpair"

app=build/Panelpair.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Panelpair"
cp Info.plist "$app/Contents/Info.plist"
# Compile the Icon Composer document into Assets.car (light, dark, tinted and clear
# renditions for macOS 26 and later) and AppIcon.icns for older systems.
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp)" >/dev/null
# English is the source language. Compile the String Catalog into sv.lproj and add the
# Swedish Info.plist strings, such as the local network permission text.
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$app/Contents/Resources" >/dev/null
cp Resources/sv.lproj/InfoPlist.strings "$app/Contents/Resources/sv.lproj/InfoPlist.strings"
codesign --force --sign - "$app"
echo "$app"

if [ "$install" = true ]; then
    target=/Applications/Panelpair.app
    pkill -x Panelpair || true
    # Wait up to 5 s for the old instance to exit before replacing its bundle.
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x Panelpair >/dev/null || break
        sleep 0.5
    done
    rm -rf "$target"
    ditto "$app" "$target"
    # Re-register the replaced bundle, so Launch Services and the Apps view pick up its icon.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f "$target"
    open "$target"
    echo "installed $target"
fi
