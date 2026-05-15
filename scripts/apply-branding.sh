#!/bin/bash
set -euo pipefail

# ------------------------------------------------------------------
# apply-branding.sh — regenerate Branding.swift from branding.yml.
#
# Most brand-derived files (Taskfile.yml, scripts/build-pkg.sh,
# scripts/postinstall-token.sh) read branding.yml at run time, so they
# do not need regeneration. The two committed files that *do* need to
# be kept in sync with branding.yml are:
#
#   - Shared/Branding.swift              (regenerated here)
#   - project.yml                        (regenerated here; XcodeGen
#                                         then turns it into the
#                                         .xcodeproj on `task brand`)
#   - scripts/<bundleIdPrefix>.poller.plist
#                                        (regenerated here)
#   - Splitflap/Splitflap.entitlements (the *.entitlements files —
#     XcodeGen regenerates these from project.yml's entitlements
#     blocks, so this script does not touch them directly. After
#     running apply-branding.sh, run `xcodegen generate` to refresh
#     the .entitlements files. `task brand` does both steps for you.)
#
# Usage:
#   bash scripts/apply-branding.sh
#
# branding.yml is a simple flat YAML so we parse it with awk; no `yq`
# dependency required.
# ------------------------------------------------------------------

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# shellcheck source=lib/branding.sh
source "${PROJECT_ROOT}/scripts/lib/branding.sh"

echo "==> Applying branding from branding.yml"
echo "    appName:              $APP_NAME"
echo "    bundleIdPrefix:       $BUNDLE_ID_PREFIX"
echo "    appGroupIdentifier:   $APP_GROUP_IDENTIFIER"
echo "    logSubsystemPrefix:   $LOG_SUBSYSTEM_PREFIX"
echo "    coBrandPrimary:       ${CO_BRAND_PRIMARY:-(none)}"
echo ""

# ------------------------------------------------------------------
# 1. Regenerate Shared/Branding.swift
# ------------------------------------------------------------------
BRANDING_SWIFT="${PROJECT_ROOT}/Shared/Branding.swift"
echo "==> Writing $BRANDING_SWIFT"

if [ -n "${CO_BRAND_PRIMARY:-}" ]; then
    CO_BRAND_LINE='    static let coBrandPrimary: String? = "'"${CO_BRAND_PRIMARY}"'"'
else
    CO_BRAND_LINE='    static let coBrandPrimary: String? = nil'
fi

cat > "$BRANDING_SWIFT" <<EOF
import Foundation

/// Brand identity values consumed at runtime by the app, widget, and poller.
///
/// This file is generated from \`branding.yml\` by \`scripts/apply-branding.sh\`
/// (invoked via \`task brand\`). Do not edit by hand — edit branding.yml and
/// regenerate. The file is committed so that opening the Xcode project
/// without first running \`task brand\` still builds with the repo's default
/// branding.
enum Branding {
    /// Product display name. Used in the app menu, About dialog, footer
    /// steady-state label, and WidgetKit display name.
    static let appName = "${APP_NAME}"

    /// Reverse-DNS prefix shared by every target's bundle identifier.
    /// Targets append \`.widget\`, \`.poller\`, etc.
    static let bundleIdPrefix = "${BUNDLE_ID_PREFIX}"

    /// App Group identifier shared by the app, widget extension, and poller
    /// for IPC and shared storage.
    static let appGroupIdentifier = "${APP_GROUP_IDENTIFIER}"

    /// \`os.Logger\` subsystem prefix. Categories append \`.poller\`, \`.widget\`,
    /// etc., to namespace unified-log entries.
    static let logSubsystemPrefix = "${LOG_SUBSYSTEM_PREFIX}"

    /// Optional co-brand shown in the footer during loading. When non-nil,
    /// the footer fades from \`appName\` to "{coBrandPrimary} × {coBrandSecondary}"
    /// while a refresh is in flight. When nil, the footer simply pulses
    /// \`appName\` during loads.
${CO_BRAND_LINE}

    /// Separator between the co-brand parties. Only used when \`coBrandPrimary\`
    /// is non-nil.
    static let coBrandSeparator = "${CO_BRAND_SEPARATOR}"

    /// The secondary party in the co-brand. Only used when \`coBrandPrimary\`
    /// is non-nil.
    static let coBrandSecondary = "${CO_BRAND_SECONDARY}"
}
EOF

# ------------------------------------------------------------------
# 2. Regenerate project.yml
# ------------------------------------------------------------------
PROJECT_YML="${PROJECT_ROOT}/project.yml"
echo "==> Writing $PROJECT_YML"

cat > "$PROJECT_YML" <<EOF
name: ${APP_NAME}
options:
  bundleIdPrefix: ${BUNDLE_ID_PREFIX}
  deploymentTarget:
    macOS: "26.0"
  generateEmptyDirectories: true

settings:
  base:
    SWIFT_VERSION: "6.2"
    MACOSX_DEPLOYMENT_TARGET: "26.0"

schemes:
  ${APP_NAME}:
    build:
      targets:
        ${APP_NAME}: all
    run:
      config: Debug
    test:
      config: Debug
    profile:
      config: Release
    analyze:
      config: Debug
    archive:
      config: Release
  VestaboardPoller:
    build:
      targets:
        VestaboardPoller: all
    run:
      config: Debug
    profile:
      config: Release
    analyze:
      config: Debug
    archive:
      config: Release

targets:
  ${APP_NAME}:
    type: application
    platform: macOS
    sources:
      - path: ${APP_NAME}
        excludes:
          - Info.plist
      - path: Shared
    info:
      path: ${APP_NAME}/Info.plist
    dependencies:
      - target: ${APP_NAME}Extension
        embed: true
        codeSign: true
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: ${BUNDLE_ID_PREFIX}
        PRODUCT_NAME: ${APP_NAME}
        CODE_SIGN_ENTITLEMENTS: ${APP_NAME}/${APP_NAME}.entitlements
        CODE_SIGN_IDENTITY: Apple Development
        CODE_SIGN_STYLE: Automatic
        REGISTER_APP_GROUPS: YES
    entitlements:
      path: ${APP_NAME}/${APP_NAME}.entitlements
      properties:
        com.apple.security.app-sandbox: true
        com.apple.security.network.client: true
        com.apple.security.application-groups:
          - ${APP_GROUP_IDENTIFIER}

  VestaboardPoller:
    type: tool
    platform: macOS
    sources:
      - path: VestaboardPoller
      - path: Shared/BoardModel.swift
      - path: Shared/Branding.swift
      - path: Shared/FlapSequence.swift
      - path: Shared/VestaboardClient.swift
      - path: Shared/MessageHistory.swift
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: ${BUNDLE_ID_PREFIX}.poller
        PRODUCT_NAME: VestaboardPoller
        CODE_SIGN_ENTITLEMENTS: VestaboardPoller/VestaboardPoller.entitlements
        CODE_SIGN_IDENTITY: Apple Development
        CODE_SIGN_STYLE: Automatic
        REGISTER_APP_GROUPS: YES
    entitlements:
      path: VestaboardPoller/VestaboardPoller.entitlements
      properties:
        com.apple.security.app-sandbox: true
        com.apple.security.network.client: true
        com.apple.security.application-groups:
          - ${APP_GROUP_IDENTIFIER}

  ${APP_NAME}Extension:
    type: app-extension
    platform: macOS
    sources:
      - path: ${APP_NAME}Extension
        excludes:
          - Info.plist
      - path: Shared
    info:
      path: ${APP_NAME}Extension/Info.plist
      properties:
        CFBundleDisplayName: ${APP_NAME}
        NSExtension:
          NSExtensionPointIdentifier: com.apple.widgetkit-extension
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: ${BUNDLE_ID_PREFIX}.widget
        PRODUCT_NAME: ${APP_NAME}Extension
        CODE_SIGN_ENTITLEMENTS: ${APP_NAME}Extension/${APP_NAME}Extension.entitlements
        CODE_SIGN_IDENTITY: Apple Development
        CODE_SIGN_STYLE: Automatic
        REGISTER_APP_GROUPS: YES
        SKIP_INSTALL: YES
    entitlements:
      path: ${APP_NAME}Extension/${APP_NAME}Extension.entitlements
      properties:
        com.apple.security.app-sandbox: true
        com.apple.security.network.client: true
        com.apple.security.application-groups:
          - ${APP_GROUP_IDENTIFIER}
EOF

# ------------------------------------------------------------------
# 3. Regenerate the launchd plist with the configured bundle ID
# ------------------------------------------------------------------
POLLER_PLIST="${PROJECT_ROOT}/scripts/${BUNDLE_ID_PREFIX}.poller.plist"
echo "==> Writing $POLLER_PLIST"

cat > "$POLLER_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${BUNDLE_ID_PREFIX}.poller</string>
	<key>Program</key>
	<string>/Applications/${APP_NAME}.app/Contents/Helpers/VestaboardPoller</string>
	<key>StartInterval</key>
	<integer>150</integer>
	<key>RunAtLoad</key>
	<true/>
	<key>StandardOutPath</key>
	<string>/tmp/vestaboard-poller.log</string>
	<key>StandardErrorPath</key>
	<string>/tmp/vestaboard-poller.err</string>
</dict>
</plist>
EOF

# Clean up stale poller plists from previous brand identities. Any
# scripts/*.poller.plist that doesn't match the current BUNDLE_ID_PREFIX
# is a leftover from a prior `branding.yml` and should be removed so the
# build-pkg script can't pick the wrong one up.
for stale in "${PROJECT_ROOT}/scripts/"*.poller.plist; do
    [ -f "$stale" ] || continue
    if [ "$stale" != "$POLLER_PLIST" ]; then
        echo "==> Removing stale plist $stale"
        rm -f "$stale"
    fi
done

echo ""
echo "==> Branding applied. Next: run \`xcodegen generate\` to refresh the .xcodeproj."
echo "    (\`task brand\` runs both steps for you.)"
