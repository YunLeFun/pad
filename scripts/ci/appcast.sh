#!/usr/bin/env bash
set -euo pipefail
app="$1"
dmg="$2"
feed="$3"
tool="$4"
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]
test "$(basename "$dmg")" = "YunPadMac-$version.dmg"
test "$(plutil -extract CFBundleIdentifier raw "$info")" = fun.yunle.pad.mac
sign() {
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$tool" --ed-key-file - "$@"
}
signature=$(sign -p "$dmg")
sign --verify "$dmg" "$signature"
swift scripts/ci/verify-update.swift "$(plutil -extract SUPublicEDKey raw "$info")" "$signature" "$dmg"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>云板</title>
    <sparkle:bundleIdentifier>fun.yunle.pad.mac</sparkle:bundleIdentifier>
    <item>
      <title>云板 $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %T +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://dl.yunle.fun/pad/macos-v$version/YunPadMac-$version.dmg"
        length="$(stat -f %z "$dmg")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
sign "$feed"
sign --verify "$feed"
