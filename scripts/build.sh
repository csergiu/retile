#!/bin/sh
# Builds build/Retile.app. Pass "debug" for a debug build plus the test-window app.
set -e
cd "$(dirname "$0")/.."
config=${1:-release}
swift build -c "$config"
bin=$(swift build -c "$config" --show-bin-path)

bundle() { # name, identifier
    app="build/$1.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS"
    cp "$bin/$1" "$app/Contents/MacOS/"
    sed -e "s/local.retile/$2/" -e "s/>Retile</>$1</" Resources/Info.plist > "$app/Contents/Info.plist"
    if [ "$1" = Retile ]; then
        mkdir -p "$app/Contents/Resources"
        xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx \
            --minimum-deployment-target 14.0 --output-partial-info-plist "$bin/icon.plist" > /dev/null
        [ -f "$app/Contents/Resources/Assets.car" ] || { echo "The app icon did not compile" >&2; exit 1; }
    fi
    # A fixed requirement lets macOS keep the Accessibility permission between local builds.
    codesign --force --sign - --identifier "$2" --requirements "=designated => identifier \"$2\"" "$app"
}

bundle Retile local.retile
if [ "$config" = debug ]; then
    bundle Fixture local.retile-fixture
    plutil -replace LSUIElement -bool false build/Fixture.app/Contents/Info.plist
    codesign --force --sign - --identifier local.retile-fixture build/Fixture.app
fi
echo "Built build/Retile.app"
