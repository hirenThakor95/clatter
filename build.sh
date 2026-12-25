#!/bin/bash
# Builds Clatter.app into build/. With "install", also puts it in Applications and opens it.
set -euo pipefail
cd "$(dirname "$0")"

id=local.clatter
app=build/Clatter.app
installed=/Applications/Clatter.app

if [[ "${1:-}" == install && -e "$installed" ]] &&
   [[ "$(plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist" 2>/dev/null)" != "$id" ]]; then
    echo "Applications already has a different app called Clatter. Move or rename it first." >&2
    exit 1
fi

swift build -c release --product Clatter

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Clatter" "$app/Contents/MacOS/"
cp App/Info.plist "$app/Contents/"
cp App/AppIcon.icns "$app/Contents/Resources/"
cp -R App/Voices "$app/Contents/Resources/"

# Signed with a developer certificate if there is one, so that macOS sees a rebuild as the same app and
# the Input Monitoring permission carries over. Without one, every build is a new app to macOS.
certificate=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ { print $2; exit }')
codesign --force --options runtime --entitlements App/Clatter.entitlements --sign "${certificate:--}" "$app"
echo "Built $app"

if [[ "${1:-}" == install ]]; then
    # Copied before anything is removed, so that if this fails the old one still works.
    rm -rf "$installed.new"
    ditto "$app" "$installed.new"
    signer() { codesign -d -r- "$installed" 2> /dev/null || true; }
    before=$(signer)
    pkill -f "^$installed/Contents/MacOS/Clatter" && sleep 1 || true
    rm -rf "$installed"
    mv "$installed.new" "$installed"
    # A permission given to an app with another signature shows as on but doesn't work. Ask afresh.
    [[ "$(signer)" == "$before" ]] || tccutil reset ListenEvent "$id" &> /dev/null || true
    open "$installed"
    echo "Installed in Applications and opened"
fi
