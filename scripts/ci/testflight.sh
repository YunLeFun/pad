#!/usr/bin/env bash
set -euo pipefail
app=6849610364
group=2bdb1059-c250-4a8c-b4bf-9063123eec5f
version=$(awk '/MARKETING_VERSION:/ {print $2}' apps/ios/project.yml)
out="$RUNNER_TEMP/testflight"
mkdir -p "$out"
export API_PRIVATE_KEYS_DIR="$RUNNER_TEMP/signing"
export ASC_PRIVATE_KEY_PATH="$API_PRIVATE_KEYS_DIR/AuthKey_$ASC_KEY_ID.p8"
export ASC_KEY_TYPE=team
export PATH="/usr/bin:$PATH"
asc builds next-build-number --app "$app" --version "$version" --platform IOS --output json > "$out/next.json"
build=$(jq -er '.nextBuildNumber' "$out/next.json")
[[ "$build" =~ ^[1-9][0-9]*$ ]]
floor=$(awk -F"'" '/CURRENT_PROJECT_VERSION:/ {print $2}' apps/ios/project.yml)
if (( build < floor )); then build=$floor; fi
echo "Building YunPad $version ($build) from $GITHUB_SHA"
sed -i '' "s/CURRENT_PROJECT_VERSION:.*/CURRENT_PROJECT_VERSION: '$build'/" apps/ios/project.yml
pnpm ios:generate
profile="$RUNNER_TEMP/signing/profile.mobileprovision"
security cms -D -i "$profile" > "$RUNNER_TEMP/signing/profile.plist"
uuid=$(plutil -extract UUID raw "$RUNNER_TEMP/signing/profile.plist")
profileDir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profileDir"
cp "$profile" "$profileDir/$uuid.mobileprovision"
archive="$out/YunPad.xcarchive"
ipa="$out/YunPad.ipa"
asc xcode archive --project apps/ios/YunPad.xcodeproj --scheme YunPad --configuration Release \
  --archive-path "$archive" --xcodebuild-flag=-destination --xcodebuild-flag=generic/platform=iOS \
  --xcodebuild-flag=CODE_SIGN_STYLE=Manual --xcodebuild-flag="CODE_SIGN_IDENTITY=Apple Distribution" \
  --xcodebuild-flag="PROVISIONING_PROFILE_SPECIFIER=YunPad AppStore" --output json > "$out/archive.json"
python3 - "$out" "$TEAM_ID" <<'PY'
import plistlib, sys
with open(sys.argv[1] + '/ExportOptions.plist', 'wb') as f:
    plistlib.dump(dict(method='app-store-connect', destination='export', signingStyle='manual',
        signingCertificate='Apple Distribution', teamID=sys.argv[2], manageAppVersionAndBuildNumber=False,
        provisioningProfiles={'fun.yunle.pad': 'YunPad AppStore'}, testFlightInternalTestingOnly=True), f)
PY
asc xcode export --archive-path "$archive" --ipa-path "$ipa" --export-options "$out/ExportOptions.plist" --output json > "$out/export.json"
common=(--bundle-id fun.yunle.pad --version "$version" --build "$build")
python3 scripts/ci/verify_release.py ipa "${common[@]}" --ipa "$ipa" --team-id "$TEAM_ID" \
  --privacy-manifest apps/ios/Resources/PrivacyInfo.xcprivacy --encryption false > "$out/check.json"
xcrun altool --validate-app "$ipa" --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --output-format json > "$out/validation.json"
test "$(shasum -a 256 "$ipa" | cut -d' ' -f1)" = "$(jq -er .sha256 "$out/check.json")"
asc builds upload --app "$app" --ipa "$ipa" --version "$version" --build-number "$build" --output json > "$out/upload.json"
asc builds wait --app "$app" --version "$version" --build-number "$build" --platform IOS --fail-on-invalid --timeout 25m --output json
verify() {
  python3 scripts/ci/verify_release.py server "${common[@]}" --app-id "$app" --group-id "$group" --phase "$1" | tee "$out/$1.json"
}
verify ready
id=$(jq -er .buildId "$out/ready.json")
asc builds add-groups --build-id "$id" --group "$group" --dry-run --output json | jq -e --arg id "$id" --arg group "$group" '.buildId == $id and .groupIds == [$group] and .dryRun == true'
if jq -e '.buildAttached == false' "$out/ready.json"; then
  asc builds add-groups --build-id "$id" --group "$group" --output json
fi
note_args=(--build-id "$id" --locale zh-Hans --output json)
asc builds test-notes list "${note_args[@]}" --paginate > "$out/notes.json"
operation=$(jq -er 'if (.data|length)==0 then "create" else "update" end' "$out/notes.json")
asc builds test-notes "$operation" "${note_args[@]}" --whats-new "$NOTES" > "$out/saved.json"
verify published
echo "TestFlight 内测已发布 · $version ($build) · $GITHUB_SHA" >> "$GITHUB_STEP_SUMMARY"
