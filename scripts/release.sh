#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${SIGN_IDENTITY:-}" == "Developer ID Application: "* && -n "${NOTARY_PROFILE:-}" ]]
[[ -z "$(git status --porcelain)" ]] || { echo "Commit the release inputs first"; exit 1; }
out=.build/release-$(git rev-parse --short HEAD)
mkdir -p .build
mkdir "$out"
git rev-parse HEAD > "$out/revision"
scripts/sparkle.sh "$out/sdk"
sdk="$out/sdk"
app="$out/Staggert.app"
contents="$app/Contents"
mkdir -p "$contents"/{Resources,MacOS,Frameworks}
swiftc -swift-version 5 -O -target arm64-apple-macosx14.0 -D PUBLIC_UPDATES \
  -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  Sources/*.swift -o "$contents/MacOS/Staggert"
cp Resources/Staggert.icns LICENSE "$contents/Resources/"
cp "$sdk/LICENSE" "$contents/Resources/Sparkle-LICENSE"
info="$contents/Info.plist"
cp Resources/Info.plist "$info"
key=xapEi57nkE10F2XU727YBaxPI7p6V08Rzy9Sxqm43/o=
account=com.samspring.Staggert
[[ "$("$sdk/bin/generate_keys" --account "$account" -p)" == "$key" ]]
plutil -insert SUPublicEDKey -string "$key" "$info"
plutil -insert SUFeedURL -string https://samspring.github.io/Staggert/appcast.xml "$info"
for option in SURequireSignedFeed SUVerifyUpdateBeforeExtraction SUEnableAutomaticChecks; do
  plutil -insert "$option" -bool YES "$info"
done
for option in SUAutomaticallyUpdate SUAllowsAutomaticUpdates SUEnableSystemProfiling SUSendProfileInfo SUAllowsPackageUpdates; do
  plutil -insert "$option" -bool NO "$info"
done
fw="$contents/Frameworks/Sparkle.framework"
ditto --noextattr --norsrc "$sdk/Sparkle.framework" "$fw"
for target in "$fw"/Versions/B/{XPCServices/Downloader.xpc,XPCServices/Installer.xpc,Autoupdate,Updater.app} "$fw"; do
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp --preserve-metadata=entitlements "$target"
done
codesign --force --entitlements Resources/Automation.entitlements --sign "$SIGN_IDENTITY" --options runtime --timestamp "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent "$app" "$out/upload.zip"
ditto -x -k "$out/upload.zip" "$out/check"
codesign --verify --strict --deep "$out/check/Staggert.app"
xcrun notarytool submit "$out/upload.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$out/notary.json"
[[ "$(plutil -extract status raw "$out/notary.json")" == Accepted ]]
xcrun stapler staple "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
name="Staggert-$version-arm64.zip"
mkdir "$out/feed"
ditto -c -k --keepParent "$app" "$out/feed/$name"
ditto -x -k "$out/feed/$name" "$out/final"
final="$out/final/Staggert.app"
codesign --verify --deep --strict "$final"
xcrun stapler validate "$final"
spctl -a -vv -t exec "$final"
(cd "$out/feed" && shasum -a 256 "$name" > "$name.sha256")
if [[ -f site/appcast.xml ]]; then cp site/appcast.xml "$out/feed/"; fi
"$sdk/bin/generate_appcast" --account "$account" --maximum-versions 0 --maximum-deltas 0 \
  --download-url-prefix "https://github.com/SamSpring/Staggert/releases/download/v$version/" "$out/feed"
"$sdk/bin/sign_update" --account "$account" --verify "$out/feed/appcast.xml"
