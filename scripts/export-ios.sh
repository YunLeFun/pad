#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_DIR="${ROOT_DIR}/apps/ios"
PROJECT_FILE="${PROJECT_DIR}/YunPad.xcodeproj"
LOCAL_XCCONFIG="${PROJECT_DIR}/Config/Local.xcconfig"
OUT_DIR="${ROOT_DIR}/build/release/ios"
TEAM_ID=""
PROFILE_NAME=""
INTERNAL_ONLY=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: export-ios.sh [options]

Archives YunPad for iOS (Release) and exports a local App Store Connect / TestFlight IPA.
Never uploads to App Store Connect or invites testers.

Options:
  --team <TEAM_ID>    Apple Developer Team ID (defaults to apps/ios/Config/Local.xcconfig)
  --profile <name>    Installed App Store provisioning profile name (uses manual export signing)
  --internal-only     Set testFlightInternalTestingOnly=true in ExportOptions.plist
  --out <dir>         Output directory (default: build/release/ios)
  --dry-run           Print planned commands without building
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --team)
      TEAM_ID="${2:-}"
      shift 2
      ;;
    --profile)
      PROFILE_NAME="${2:-}"
      shift 2
      ;;
    --internal-only)
      INTERNAL_ONLY=1
      shift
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

TEAM_ID="$(read_team_id || true)"
ARCHIVE_PATH="${OUT_DIR}/YunPad.xcarchive"
EXPORT_DIR="${OUT_DIR}/export"
EXPORT_OPTIONS="${OUT_DIR}/ExportOptions.plist"
INTERNAL_BOOL="false"
if [[ ${INTERNAL_ONLY} -eq 1 ]]; then
  INTERNAL_BOOL="true"
fi

if [[ ${DRY_RUN} -eq 1 ]]; then
  echo "[dry-run] Team ID: ${TEAM_ID:-<missing: pass --team or set DEVELOPMENT_TEAM in apps/ios/Config/Local.xcconfig>}"
  echo "[dry-run] Profile: ${PROFILE_NAME:-<automatic>}"
  echo "[dry-run] testFlightInternalTestingOnly: ${INTERNAL_BOOL}"
  echo "[dry-run] Output:  ${EXPORT_DIR}"
  echo "[dry-run] 1. pnpm --dir \"${ROOT_DIR}\" ios:generate"
  echo "[dry-run] 2. xcodebuild -project \"${PROJECT_FILE}\" -scheme YunPad -configuration Release -destination 'generic/platform=iOS' -archivePath \"${ARCHIVE_PATH}\" DEVELOPMENT_TEAM=\"${TEAM_ID:-<TEAM_ID>}\" archive"
  echo "[dry-run] 3. xcodebuild -exportArchive -archivePath \"${ARCHIVE_PATH}\" -exportPath \"${EXPORT_DIR}\" -exportOptionsPlist \"${EXPORT_OPTIONS}\""
  exit 0
fi

if [[ -z "${TEAM_ID}" ]]; then
  echo "Error: DEVELOPMENT_TEAM is not set. Pass --team <TEAM_ID> or configure apps/ios/Config/Local.xcconfig." >&2
  exit 1
fi

rm -rf "${ARCHIVE_PATH}" "${EXPORT_DIR}"
mkdir -p "${OUT_DIR}"

echo "==> Generating YunPad Xcode project..."
pnpm --dir "${ROOT_DIR}" ios:generate

if [[ -n "${PROFILE_NAME}" ]]; then
  cat > "${EXPORT_OPTIONS}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>app-store-connect</string>
  <key>destination</key>
  <string>export</string>
  <key>signingStyle</key>
  <string>manual</string>
  <key>signingCertificate</key>
  <string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>fun.yunle.pad</key>
    <string>${PROFILE_NAME}</string>
  </dict>
  <key>teamID</key>
  <string>${TEAM_ID}</string>
  <key>manageAppVersionAndBuildNumber</key>
  <false/>
  <key>testFlightInternalTestingOnly</key>
  <${INTERNAL_BOOL}/>
</dict>
</plist>
EOF
else
  cat > "${EXPORT_OPTIONS}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>app-store-connect</string>
  <key>destination</key>
  <string>export</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>teamID</key>
  <string>${TEAM_ID}</string>
  <key>manageAppVersionAndBuildNumber</key>
  <false/>
  <key>testFlightInternalTestingOnly</key>
  <${INTERNAL_BOOL}/>
</dict>
</plist>
EOF
fi

echo "==> Archiving YunPad (Release)..."
xcodebuild \
  -project "${PROJECT_FILE}" \
  -scheme YunPad \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "${ARCHIVE_PATH}" \
  DEVELOPMENT_TEAM="${TEAM_ID}" \
  archive

echo "==> Exporting local IPA..."
# Prepend /usr/bin so Xcode's /usr/bin/rsync does not invoke Homebrew rsync for its local helper.
PATH="/usr/bin:/bin:/usr/sbin:/sbin:${PATH}" xcodebuild \
  -exportArchive \
  -archivePath "${ARCHIVE_PATH}" \
  -exportPath "${EXPORT_DIR}" \
  -exportOptionsPlist "${EXPORT_OPTIONS}"

echo ""
echo "Done. Exported files:"
ls -lh "${EXPORT_DIR}"
echo "Next: upload the .ipa using Apple Transporter, asc builds upload, or Xcode Organizer."
