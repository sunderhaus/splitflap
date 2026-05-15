#!/bin/bash
set -euo pipefail

# ------------------------------------------------------------------
# build-pkg.sh — Build the app and wrap it in a signed .pkg suitable
# for managed-deployment (JAMF / Intune / Kandji / etc.).
#
# Prerequisites:
#   - Xcode (with command-line tools)
#   - xcodegen (brew install xcodegen)
#   - Signing identities in the login keychain (see Quickstart in
#     README.md).
#
# Usage:
#   ./scripts/build-pkg.sh
#
# Required environment variables (no defaults — set in signing.env):
#   INSTALLER_IDENTITY  Signing identity for the .pkg, e.g.:
#                       "3rd Party Mac Developer Installer: Your Name (TEAMID)"
#
# Optional environment variables:
#   DEVELOPMENT_TEAM    Apple Developer team ID. If unset, xcodebuild
#                       uses whichever team automatic signing selects.
#   SIGNING_IDENTITY    Code-signing identity for the app
#                       (default: "Apple Development")
#   INSTALL_PATH        Where the app will be placed on target machines
#                       (default: /Applications)
#   VERSION             Version string embedded in the .pkg
#                       (default: read from Info.plist)
# ------------------------------------------------------------------

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Load brand values ($APP_NAME, $BUNDLE_ID_PREFIX, etc.) from branding.yml.
# shellcheck source=lib/branding.sh
source "${PROJECT_ROOT}/scripts/lib/branding.sh"

BUILD_DIR="${PROJECT_ROOT}/build"
ARCHIVE_PATH="${BUILD_DIR}/${APP_NAME}.xcarchive"
EXPORT_PATH="${BUILD_DIR}/export"
PKG_OUTPUT_DIR="${BUILD_DIR}/pkg"
SCHEME="${APP_NAME}"
PROJECT_FILE="${PROJECT_ROOT}/${APP_NAME}.xcodeproj"

SIGNING_IDENTITY="${SIGNING_IDENTITY:-Apple Development}"

if [ -z "${INSTALLER_IDENTITY:-}" ]; then
    echo "ERROR: INSTALLER_IDENTITY is not set." >&2
    echo "Set it in signing.env, e.g.:" >&2
    echo '  export INSTALLER_IDENTITY="3rd Party Mac Developer Installer: Your Name (TEAMID)"' >&2
    exit 1
fi

INSTALL_PATH="${INSTALL_PATH:-/Applications}"

# Build extra xcodebuild args. DEVELOPMENT_TEAM is only passed if set —
# otherwise Xcode's automatic signing picks the user's selected team.
XCODEBUILD_TEAM_ARG=""
if [ -n "${DEVELOPMENT_TEAM:-}" ]; then
    XCODEBUILD_TEAM_ARG="DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
fi

# Read version from Info.plist if not overridden
if [ -z "${VERSION:-}" ]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
        "${PROJECT_ROOT}/${APP_NAME}/Info.plist")
fi

echo "==> Configuration"
echo "    App Name:           ${APP_NAME}"
echo "    Bundle ID Prefix:   ${BUNDLE_ID_PREFIX}"
echo "    Version:            ${VERSION}"
echo "    Signing Identity:   ${SIGNING_IDENTITY}"
echo "    Installer Identity: ${INSTALLER_IDENTITY}"
echo "    Development Team:   ${DEVELOPMENT_TEAM:-(automatic)}"
echo "    Install Path:       ${INSTALL_PATH}"
echo ""

# Clean previous build
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

# ------------------------------------------------------------------
# 1. Generate the Xcode project
# ------------------------------------------------------------------
echo "==> Generating Xcode project..."
(cd "${PROJECT_ROOT}" && xcodegen generate)

# ------------------------------------------------------------------
# 2. Build the app
# ------------------------------------------------------------------
echo "==> Building app..."
xcodebuild build \
    -project "${PROJECT_FILE}" \
    -scheme "${SCHEME}" \
    -configuration Release \
    -derivedDataPath "${BUILD_DIR}/DerivedData" \
    CODE_SIGN_IDENTITY="${SIGNING_IDENTITY}" \
    CODE_SIGN_STYLE=Automatic \
    ${XCODEBUILD_TEAM_ARG}

# ------------------------------------------------------------------
# 3. Build the poller
# ------------------------------------------------------------------
echo "==> Building poller..."
xcodebuild build \
    -project "${PROJECT_FILE}" \
    -scheme "VestaboardPoller" \
    -configuration Release \
    -derivedDataPath "${BUILD_DIR}/DerivedData" \
    CODE_SIGN_IDENTITY="${SIGNING_IDENTITY}" \
    CODE_SIGN_STYLE=Automatic \
    ${XCODEBUILD_TEAM_ARG}

# ------------------------------------------------------------------
# 4. Locate the built .app and poller binary
# ------------------------------------------------------------------
APP_PATH=$(find "${BUILD_DIR}/DerivedData/Build/Products/Release" -name "*.app" -maxdepth 1 | head -1)

if [ -z "${APP_PATH}" ] || [ ! -d "${APP_PATH}" ]; then
    echo "ERROR: Built .app not found in ${BUILD_DIR}/DerivedData/Build/Products/Release"
    exit 1
fi

POLLER_PATH="${BUILD_DIR}/DerivedData/Build/Products/Release/VestaboardPoller"
if [ ! -f "${POLLER_PATH}" ]; then
    echo "ERROR: VestaboardPoller binary not found at ${POLLER_PATH}"
    exit 1
fi

echo "==> Found app: ${APP_PATH}"
echo "==> Found poller: ${POLLER_PATH}"

# ------------------------------------------------------------------
# 5. Embed the poller in the app bundle
# ------------------------------------------------------------------
echo "==> Embedding poller in app bundle..."
mkdir -p "${APP_PATH}/Contents/Helpers"
cp "${POLLER_PATH}" "${APP_PATH}/Contents/Helpers/VestaboardPoller"

# Resolve the exact signing identity that xcodebuild used, to avoid
# ambiguity when multiple "Apple Development" certs exist in the keychain.
APP_SIGN_ID=$(codesign -d --verbose=2 "${APP_PATH}" 2>&1 | sed -n 's/^Authority=//p' | head -1)
echo "==> Re-signing app bundle with: ${APP_SIGN_ID}"

# Sign inside-out so the extension keeps the entitlements that xcodebuild
# originally embedded (sandbox, network, app-groups).  Using --deep would
# re-sign every nested binary without --entitlements, stripping them.
codesign --force --sign "${APP_SIGN_ID}" \
    --entitlements "${PROJECT_ROOT}/VestaboardPoller/VestaboardPoller.entitlements" \
    "${APP_PATH}/Contents/Helpers/VestaboardPoller"
codesign --force --sign "${APP_SIGN_ID}" \
    --entitlements "${PROJECT_ROOT}/${APP_NAME}/${APP_NAME}.entitlements" \
    "${APP_PATH}"
codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

mkdir -p "${EXPORT_PATH}"
cp -R "${APP_PATH}" "${EXPORT_PATH}/"

# ------------------------------------------------------------------
# 6. Prepare the launchd plist for installation
# ------------------------------------------------------------------
echo "==> Preparing launchd plist..."
LAUNCHD_STAGING="${BUILD_DIR}/LaunchAgents"
LAUNCHD_PLIST_NAME="${BUNDLE_ID_PREFIX}.poller.plist"
mkdir -p "${LAUNCHD_STAGING}"
cp "${PROJECT_ROOT}/scripts/${LAUNCHD_PLIST_NAME}" "${LAUNCHD_STAGING}/"

# ------------------------------------------------------------------
# 7. Build the .pkg installer
# ------------------------------------------------------------------
echo "==> Building .pkg..."
mkdir -p "${PKG_OUTPUT_DIR}"

APP_BUNDLE_NAME=$(basename "${APP_PATH}")
COMPONENT_PLIST="${BUILD_DIR}/component.plist"

# --- App component ---
# Generate a component plist, then disable relocation so the installer
# always places the app at INSTALL_PATH instead of "upgrading" an
# existing copy found elsewhere on disk.
pkgbuild --analyze \
    --root "${EXPORT_PATH}" \
    "${COMPONENT_PLIST}"

/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "${COMPONENT_PLIST}"

APP_PKG="${BUILD_DIR}/app.pkg"
pkgbuild \
    --root "${EXPORT_PATH}" \
    --install-location "${INSTALL_PATH}" \
    --component-plist "${COMPONENT_PLIST}" \
    --identifier "${BUNDLE_ID_PREFIX}" \
    --version "${VERSION}" \
    "${APP_PKG}"

# --- LaunchAgent component ---
LAUNCHD_PKG="${BUILD_DIR}/launchagent.pkg"
pkgbuild \
    --root "${LAUNCHD_STAGING}" \
    --install-location "/Library/LaunchAgents" \
    --identifier "${BUNDLE_ID_PREFIX}.poller.launchagent" \
    --version "${VERSION}" \
    "${LAUNCHD_PKG}"

# --- Combine into a single signed distribution package ---
DISTRIBUTION_XML="${BUILD_DIR}/distribution.xml"
cat > "${DISTRIBUTION_XML}" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>${APP_NAME}</title>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <choices-outline>
        <line choice="app"/>
        <line choice="launchagent"/>
    </choices-outline>
    <choice id="app" title="${APP_NAME} App">
        <pkg-ref id="${BUNDLE_ID_PREFIX}"/>
    </choice>
    <choice id="launchagent" title="Background Poller">
        <pkg-ref id="${BUNDLE_ID_PREFIX}.poller.launchagent"/>
    </choice>
    <pkg-ref id="${BUNDLE_ID_PREFIX}" version="${VERSION}" installKBytes="0">
        app.pkg
    </pkg-ref>
    <pkg-ref id="${BUNDLE_ID_PREFIX}.poller.launchagent" version="${VERSION}" installKBytes="0">
        launchagent.pkg
    </pkg-ref>
</installer-gui-script>
EOF

UNSIGNED_PKG="${BUILD_DIR}/${APP_NAME}-${VERSION}-unsigned.pkg"
productbuild \
    --distribution "${DISTRIBUTION_XML}" \
    --package-path "${BUILD_DIR}" \
    "${UNSIGNED_PKG}"

# ------------------------------------------------------------------
# 8. Sign the .pkg with the installer identity
# ------------------------------------------------------------------
echo "==> Signing .pkg with: ${INSTALLER_IDENTITY}"
PKG_PATH="${PKG_OUTPUT_DIR}/${APP_NAME}-${VERSION}.pkg"
productsign \
    --sign "${INSTALLER_IDENTITY}" \
    "${UNSIGNED_PKG}" \
    "${PKG_PATH}"
rm -f "${UNSIGNED_PKG}"

echo ""
echo "==> Package built successfully!"
echo "    ${PKG_PATH}"
echo ""
echo "    Contents:"
echo "    - ${APP_NAME}.app                  -> ${INSTALL_PATH}/"
echo "    - VestaboardPoller                 -> ${INSTALL_PATH}/${APP_NAME}.app/Contents/Helpers/"
echo "    - ${LAUNCHD_PLIST_NAME}            -> /Library/LaunchAgents/"
echo ""
echo "    NOTE: This package is signed for managed-deployment (MDM)."
echo "    For non-MDM distribution, use Developer ID certificates and notarize."
