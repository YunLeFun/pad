#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_DIR="${ROOT_DIR}/apps/mac"
PROJECT_FILE="${PROJECT_DIR}/YunPadMac.xcodeproj"
LOCAL_XCCONFIG="${PROJECT_DIR}/Config/Local.xcconfig"
OUT_DIR="${ROOT_DIR}/build/release/mac"
TEAM_ID=""
NOTARIZE_PROFILE=""
NOTARIZE_ASC=0
NOTARIZE_ASC_CONFIG="${HOME}/.asc/config.json"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: release-mac.sh [options]

Archives YunPadMac with Developer ID signing, creates a distributable DMG,
and optionally submits it for Apple notarization and stapling.
Never uploads artifacts or modifies Apple account state.

Options:
  --team <TEAM_ID>              Apple Developer Team ID (defaults to apps/mac/Config/Local.xcconfig)
  --notarize-profile <name>     notarytool keychain profile name for notarization & stapling
  --notarize-asc                Use App Store Connect API key from ~/.asc/config.json for notarization
  --notarize-asc-config <path>  Override path to asc config JSON (implies --notarize-asc)
  --out <dir>                   Output directory (default: build/release/mac)
  --dry-run                     Print planned commands without building
  -h, --help                    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --team)
      TEAM_ID="${2:-}"
      shift 2
      ;;
    --notarize-profile)
      NOTARIZE_PROFILE="${2:-}"
      shift 2
      ;;
    --notarize-asc)
      NOTARIZE_ASC=1
      shift
      ;;
    --notarize-asc-config)
      NOTARIZE_ASC=1
      NOTARIZE_ASC_CONFIG="${2:-}"
      shift 2
      ;;
    --out)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

read_team_id() {
  if [[ -n "${TEAM_ID}" ]]; then
    echo "${TEAM_ID}"
    return
  fi
  if [[ -f "${LOCAL_XCCONFIG}" ]]; then
    awk -F'=' '/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "${LOCAL_XCCONFIG}"
  fi
}

read_asc_fields() {
  python3 - "$1" <<'PY'
import json, os, shutil, subprocess, sys

config_path = os.path.expanduser(sys.argv[1])
key_id = ""
issuer_id = ""
key_path = ""

if os.path.isfile(config_path):
    with open(config_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    key_id = str(data.get("key_id") or "").strip()
    issuer_id = str(data.get("issuer_id") or "").strip()
    raw_path = str(data.get("private_key_path") or "").strip()
    if raw_path:
        key_path = os.path.expanduser(raw_path)

if (not key_id or not issuer_id or not key_path) and shutil.which("asc"):
    status = subprocess.run(["asc", "auth", "status", "--output", "json"], capture_output=True, text=True)
    if status.returncode == 0 and status.stdout.strip():
        parsed = json.loads(status.stdout)
        creds = parsed.get("credentials") or parsed.get("profiles") or []
        if isinstance(creds, list):
            chosen = next((c for c in creds if c.get("default") or c.get("isDefault")), creds[0] if creds else None)
            if isinstance(chosen, dict) and not key_id:
                key_id = str(chosen.get("keyId") or chosen.get("key_id") or "").strip()
    if not issuer_id:
        iss = subprocess.run(["asc", "auth", "issuer-id"], capture_output=True, text=True)
        if iss.returncode == 0:
            issuer_id = iss.stdout.strip().splitlines()[-1].strip() if iss.stdout.strip() else ""
    if key_id and not key_path:
        candidate = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
        if os.path.isfile(candidate):
            key_path = candidate

if not key_id or not issuer_id or not key_path:
    raise SystemExit("Error: could not resolve App Store Connect key_id, issuer_id, or private_key_path from config or asc keychain")
if not os.path.isfile(key_path):
    raise SystemExit(f"Error: private key file not found at {key_path}")
print(key_id)
print(issuer_id)
print(key_path)
PY
}

TEAM_ID="$(read_team_id || true)"
VERSION="$(awk -F':' '/MARKETING_VERSION:/ { gsub(/[[:space:]'"'"'"]/, "", $2); print $2; exit }' "${PROJECT_DIR}/project.yml")"
VERSION="${VERSION:-0.1.0}"

ARCHIVE_PATH="${OUT_DIR}/YunPadMac.xcarchive"
EXPORT_DIR="${OUT_DIR}/export"
EXPORT_OPTIONS="${OUT_DIR}/ExportOptions.plist"
DMG_STAGING="${OUT_DIR}/dmg-staging"
DMG_PATH="${OUT_DIR}/YunPadMac-${VERSION}.dmg"

if [[ ${DRY_RUN} -eq 1 ]]; then
  echo "[dry-run] Version: ${VERSION}"
  echo "[dry-run] Team ID: ${TEAM_ID:-<missing: pass --team or set DEVELOPMENT_TEAM in apps/mac/Config/Local.xcconfig>}"
  echo "[dry-run] Output:  ${DMG_PATH}"
  echo "[dry-run] 1. pnpm --dir \"${ROOT_DIR}\" mac:generate"
  echo "[dry-run] 2. xcodebuild -project \"${PROJECT_FILE}\" -scheme YunPadMac -configuration Release -destination 'generic/platform=macOS' -archivePath \"${ARCHIVE_PATH}\" DEVELOPMENT_TEAM=\"${TEAM_ID:-<TEAM_ID>}\" archive"
  echo "[dry-run] 3. xcodebuild -exportArchive -archivePath \"${ARCHIVE_PATH}\" -exportPath \"${EXPORT_DIR}\" -exportOptionsPlist \"${EXPORT_OPTIONS}\""
  echo "[dry-run] 4. hdiutil create -volname \"YunPad\" -srcfolder \"${DMG_STAGING}\" -ov -format UDZO \"${DMG_PATH}\""
  if [[ -n "${NOTARIZE_PROFILE}" ]]; then
    echo "[dry-run] 5. xcrun notarytool submit \"${DMG_PATH}\" --keychain-profile \"${NOTARIZE_PROFILE}\" --wait"
    echo "[dry-run] 6. xcrun stapler staple \"${DMG_PATH}\""
  elif [[ ${NOTARIZE_ASC} -eq 1 ]]; then
    echo "[dry-run] 5. xcrun notarytool submit \"${DMG_PATH}\" --key <from ${NOTARIZE_ASC_CONFIG}> --key-id <key_id> --issuer <issuer_id> --wait"
    echo "[dry-run] 6. xcrun stapler staple \"${DMG_PATH}\""
  else
    echo "[dry-run] 5. (skip notarization: pass --notarize-profile <profile> or --notarize-asc to enable)"
  fi
  echo "[dry-run] 7. codesign --verify --deep --strict \"${EXPORT_DIR}/YunPadMac.app\""
  echo "[dry-run] 8. spctl --assess --type open --context context:primary-signature --verbose \"${DMG_PATH}\""
  exit 0
fi

if [[ -z "${TEAM_ID}" ]]; then
  echo "Error: DEVELOPMENT_TEAM is not set. Pass --team <TEAM_ID> or configure apps/mac/Config/Local.xcconfig." >&2
  exit 1
fi

ASC_KEY_ID=""
ASC_ISSUER_ID=""
ASC_KEY_PATH=""
if [[ ${NOTARIZE_ASC} -eq 1 && -z "${NOTARIZE_PROFILE}" ]]; then
  if [[ ! -f "${NOTARIZE_ASC_CONFIG}" ]]; then
    echo "Error: asc config not found at ${NOTARIZE_ASC_CONFIG}" >&2
    exit 1
  fi
  ASC_RAW="$(read_asc_fields "${NOTARIZE_ASC_CONFIG}")"
  ASC_LINES=()
  while IFS= read -r line; do
    ASC_LINES+=("${line}")
  done <<< "${ASC_RAW}"
  ASC_KEY_ID="${ASC_LINES[0]}"
  ASC_ISSUER_ID="${ASC_LINES[1]}"
  ASC_KEY_PATH="${ASC_LINES[2]}"
fi

rm -rf "${ARCHIVE_PATH}" "${EXPORT_DIR}" "${DMG_STAGING}" "${DMG_PATH}"
mkdir -p "${OUT_DIR}" "${DMG_STAGING}"

echo "==> Generating YunPadMac Xcode project..."
pnpm --dir "${ROOT_DIR}" mac:generate

cat > "${EXPORT_OPTIONS}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>signingStyle</key>
  <string>manual</string>
  <key>signingCertificate</key>
  <string>Developer ID Application</string>
  <key>teamID</key>
  <string>${TEAM_ID}</string>
</dict>
</plist>
EOF

echo "==> Archiving YunPadMac (Release)..."
xcodebuild \
  -project "${PROJECT_FILE}" \
  -scheme YunPadMac \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "${ARCHIVE_PATH}" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  DEVELOPMENT_TEAM="${TEAM_ID}" \
  archive

echo "==> Exporting Developer ID app..."
xcodebuild \
  -exportArchive \
  -archivePath "${ARCHIVE_PATH}" \
  -exportPath "${EXPORT_DIR}" \
  -exportOptionsPlist "${EXPORT_OPTIONS}"

APP_PATH="${EXPORT_DIR}/YunPadMac.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "Error: exported app not found at ${APP_PATH}" >&2
  exit 1
fi

echo "==> Verifying app signature..."
codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

echo "==> Creating DMG..."
cp -R "${APP_PATH}" "${DMG_STAGING}/YunPadMac.app"
ln -s /Applications "${DMG_STAGING}/Applications"
hdiutil create -volname "YunPad" -srcfolder "${DMG_STAGING}" -ov -format UDZO "${DMG_PATH}"
rm -rf "${DMG_STAGING}"

if [[ -n "${NOTARIZE_PROFILE}" ]]; then
  echo "==> Submitting DMG for notarization (profile: ${NOTARIZE_PROFILE})..."
  xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARIZE_PROFILE}" --wait
  echo "==> Stapling notarization ticket..."
  xcrun stapler staple "${DMG_PATH}"
  echo "==> Validating notarization ticket & Gatekeeper status..."
  xcrun stapler validate "${DMG_PATH}"
  spctl --assess --type execute --verbose "${APP_PATH}"
elif [[ ${NOTARIZE_ASC} -eq 1 ]]; then
  echo "==> Submitting DMG for notarization via App Store Connect API key (${ASC_KEY_ID})..."
  xcrun notarytool submit "${DMG_PATH}" --key "${ASC_KEY_PATH}" --key-id "${ASC_KEY_ID}" --issuer "${ASC_ISSUER_ID}" --wait
  echo "==> Stapling notarization ticket..."
  xcrun stapler staple "${DMG_PATH}"
  echo "==> Validating notarization ticket & Gatekeeper status..."
  xcrun stapler validate "${DMG_PATH}"
  spctl --assess --type execute --verbose "${APP_PATH}"
else
  echo "Note: Notarization skipped. Re-run with --notarize-profile <profile> or --notarize-asc before public distribution."
fi

echo ""
echo "Done: ${DMG_PATH}"
shasum -a 256 "${DMG_PATH}"
