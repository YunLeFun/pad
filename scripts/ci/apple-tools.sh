#!/usr/bin/env bash
set -euo pipefail

# Select the SDK for both xcodebuild and the system asset catalog service.
if [[ $(sw_vers -productVersion) == 15.* ]]; then
  sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer
  xcodebuild -version
fi

# Use the same verified binaries on Intel and Apple Silicon, without a source build.
tools="$RUNNER_TEMP/apple-tools"
mkdir -p "$tools"
cd "$tools"
download() {
  curl -fsSL --retry 3 --max-time 120 -o "$1" "$2"
  echo "$3  $1" | shasum -a 256 -c
}
download xcodegen.zip https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip \
  4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806
unzip -qo xcodegen.zip
./xcodegen/bin/xcodegen --version
echo "$tools/xcodegen/bin" >> "$GITHUB_PATH"

if [[ ${MODE:-} == publish && ${PLATFORM:-} == ios ]]; then
  case "$(uname -m)" in
    arm64) arch=arm64; sha=8445a2110c4472e926bac69cf90ebcec91a28e4eb142b6d2c81fc4addb16aaae ;;
    x86_64) arch=amd64; sha=82d5ce6c0ad63a9eacf56d618a4d3a0f9d6a10ae684a5b58cc2b89760f22311c ;;
    *) exit 1 ;;
  esac
  download asc "https://github.com/rorkai/App-Store-Connect-CLI/releases/download/5.14.3/asc_5.14.3_macOS_$arch" "$sha"
  chmod +x asc
  ./asc version
  echo "$tools" >> "$GITHUB_PATH"
fi
