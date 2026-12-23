#!/bin/zsh
# Builds the app and wraps it in a .app in ./build. Every name and identifier comes from branding.env.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
source "${BRANDING_FILE:-./branding.env}"

# At most BUILD_JOBS compilers at once (default 2), so the build doesn't take over the Mac.
JOBS="${BUILD_JOBS:-2}"
# Source paths compiled in as text (assert messages, #file) are written relative to the project, so the app carries
# no folder names from the build machine.
PREFIX_MAP=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=." -Xcxx "-ffile-prefix-map=$PWD=.")
swift build -c "$CONFIG" -j "$JOBS" "${PREFIX_MAP[@]}"
BIN_DIR="$(swift build -c "$CONFIG" -j "$JOBS" "${PREFIX_MAP[@]}" --show-bin-path)"
APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacApp" "$APP/Contents/MacOS/$APP_NAME"
# Drop debug symbols and local symbol names: they carry the build machine's folder paths, which must not ship.
strip -S -x "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Languages.json Resources/NppCommandIDs.json "$APP/Contents/Resources/"
cp -R Resources/Completion "$APP/Contents/Resources/"
cp -R Resources/FunctionList "$APP/Contents/Resources/"
cp -R Resources/Themes "$APP/Contents/Resources/"
cp -R Resources/Extensions "$APP/Contents/Resources/"
cp Resources/ExtensionsGuide.md "$APP/Contents/Resources/"
[ -d Resources/Model ] && cp -R Resources/Model "$APP/Contents/Resources/"
# Interface text (M9): the String Catalog becomes <language>.lproj/Localizable.strings; the languages are declared so
# System Settings › General › Language & Region can pick one per app.
python3 scripts/localize.py check
if xcrun --find xcstringstool >/dev/null 2>&1; then
  xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
else
  echo "note: xcstringstool (Xcode) not found; the interface stays in English" >&2
fi
mkdir -p "$APP/Contents/Resources/en.lproj"
LOCALIZATIONS=$(python3 -c 'import json,sys; d=json.load(open("Resources/Localizable.xcstrings")); ls={"en"}; [ls.update(v.get("localizations",{}).keys()) for v in d["strings"].values()]; print("".join("<string>%s</string>" % l for l in sorted(ls)))')

# Scintilla's cursor and info-bar images, looked up in the main bundle as TIFF.
for png in Vendor/scintilla/cocoa/res/*.png(N); do
  name=${png:t:r}
  [[ $name == *@2x ]] && continue
  if [ -f "${png:r}@2x.png" ]; then
    tiffutil -cathidpicheck "$png" "${png:r}@2x.png" -out "$APP/Contents/Resources/$name.tiff" >/dev/null 2>&1
  else
    sips -s format tiff "$png" --out "$APP/Contents/Resources/$name.tiff" >/dev/null
  fi
done

# The command-line tool: a small script that hands its arguments to the app (see Help › Command Line Arguments…).
mkdir -p "$APP/Contents/Resources/bin"
cat > "$APP/Contents/Resources/bin/$COMMAND_NAME" <<TOOL
#!/bin/zsh
# $APP_NAME command-line tool: opens files in $APP_NAME and passes options to it. Try: $COMMAND_NAME --help
app=\${0:A:h:h:h:h}
exec "\$app/Contents/MacOS/$APP_NAME" --cli "\$@"
TOOL
chmod +x "$APP/Contents/Resources/bin/$COMMAND_NAME"

# Licence notices of the third-party code, shown in the About box.
./scripts/make-notices.sh "$APP/Contents/Resources/ThirdPartyNotices.txt"

[ -f Packaging/AppIcon.icns ] || { swift scripts/make-icon.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o Packaging/AppIcon.icns; }
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Versions of the vendored libraries, for Help › Debug Info.
vv() { local v=$(tr -dc 0-9 < "Vendor/$1/version.txt"); print -r -- "${v[1]}.${v[2]}.${v[3,-1]}"; }
LIBRARIES="Scintilla $(vv scintilla), Lexilla $(vv lexilla), Boost.Regex $(sed -E 's/^boost-([0-9.]+).*/\1/' Vendor/boost-regex/version.txt)"

xml() { print -r -- "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleDisplayName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleIdentifier</key><string>$(xml "$BUNDLE_ID")</string>
  <key>CFBundleExecutable</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array>$LOCALIZATIONS</array>
  <key>CFBundleShortVersionString</key><string>$(xml "$VERSION")</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>AppUpdateFeed</key><string>$(xml "${UPDATE_FEED_URL:-}")</string>
  <key>AppHomePage</key><string>$(xml "${HOME_URL:-}")</string>
  <key>AppSourcePage</key><string>$(xml "${SOURCE_URL:-}")</string>
  <key>AppManualPage</key><string>$(xml "${MANUAL_URL:-}")</string>
  <key>AppForumPage</key><string>$(xml "${FORUM_URL:-}")</string>
  <key>AppLibraries</key><string>$(xml "$LIBRARIES")</string>
  <key>AppCommandName</key><string>$(xml "$COMMAND_NAME")</string>
  <key>NSHumanReadableCopyright</key><string>$(xml "${COPYRIGHT:-}")</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Open in $(xml "$APP_NAME")</string></dict>
      <key>NSMessage</key><string>openFiles</string>
      <key>NSPortName</key><string>$(xml "$APP_NAME")</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.text</string><string>public.data</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>New $(xml "$APP_NAME") Document with Selection</string></dict>
      <key>NSMessage</key><string>newDocumentWithText</string>
      <key>NSPortName</key><string>$(xml "$APP_NAME")</string>
      <key>NSSendTypes</key><array><string>public.utf8-plain-text</string></array>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Text</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Default</string>
      <key>LSItemContentTypes</key><array><string>public.plain-text</string><string>public.source-code</string><string>public.script</string><string>public.xml</string><string>public.json</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Any File</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.text</string><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# Signing: our self-signed "Grabwell Utilities" certificate when this Mac has it (the app keeps its macOS permissions
# and Keychain access across updates), otherwise ad hoc. Setup and backup: ~/.grabwell-signing/README.txt.
SIGN_DIR="${GRABWELL_SIGNING_DIR:-$HOME/.grabwell-signing}"
SIGN_KC="$HOME/Library/Keychains/grabwell-signing.keychain-db"
if [ -f "$SIGN_DIR/keychain-password.txt" ] && [ -f "$SIGN_KC" ]; then
  security unlock-keychain -p "$(cat "$SIGN_DIR/keychain-password.txt")" "$SIGN_KC"
  SIGN_ARGS=(--keychain "$SIGN_KC" --sign "Grabwell Utilities")
else
  SIGN_ARGS=(--sign -)
fi
codesign --force "${SIGN_ARGS[@]}" "$APP" >/dev/null 2>&1 || true
echo "built $APP"
