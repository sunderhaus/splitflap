#!/bin/bash
# ------------------------------------------------------------------
# branding.sh — sourceable helper that loads brand values from
# branding.yml into shell variables.
#
# Usage:
#   source "$(dirname "$0")/lib/branding.sh"
#   # Now: $APP_NAME, $BUNDLE_ID_PREFIX, $APP_GROUP_IDENTIFIER,
#   # $LOG_SUBSYSTEM_PREFIX, $CO_BRAND_PRIMARY, $CO_BRAND_SEPARATOR,
#   # $CO_BRAND_SECONDARY are set.
#
# branding.yml is a flat YAML file with top-level scalar keys, so we
# parse it with a small awk pipeline instead of depending on `yq`.
# ------------------------------------------------------------------

_branding_repo_root() {
    # Walk up from this file's directory until we find branding.yml.
    local dir
    dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
    while [ "$dir" != "/" ]; do
        if [ -f "$dir/branding.yml" ]; then
            echo "$dir"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    echo "ERROR: branding.yml not found in any parent directory" >&2
    return 1
}

BRANDING_REPO_ROOT="$(_branding_repo_root)"
BRANDING_FILE="${BRANDING_REPO_ROOT}/branding.yml"

# Read a top-level scalar key from branding.yml. Strips surrounding
# quotes and leading/trailing whitespace. Returns the empty string if
# the key is missing.
read_brand() {
    awk -v key="$1" '
        $0 ~ "^[[:space:]]*"key"[[:space:]]*:" {
            sub(/^[^:]*:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*$/, "")
            gsub(/^"|"$/, "")
            gsub(/^'\''|'\''$/, "")
            print
            exit
        }
    ' "$BRANDING_FILE"
}

APP_NAME="$(read_brand appName)"
BUNDLE_ID_PREFIX="$(read_brand bundleIdPrefix)"
APP_GROUP_IDENTIFIER="$(read_brand appGroupIdentifier)"
LOG_SUBSYSTEM_PREFIX="$(read_brand logSubsystemPrefix)"
CO_BRAND_PRIMARY="$(read_brand coBrandPrimary)"
CO_BRAND_SEPARATOR="$(read_brand coBrandSeparator)"
CO_BRAND_SECONDARY="$(read_brand coBrandSecondary)"

if [ -z "$APP_NAME" ] || [ -z "$BUNDLE_ID_PREFIX" ] || [ -z "$APP_GROUP_IDENTIFIER" ]; then
    echo "ERROR: branding.yml is missing required keys (appName, bundleIdPrefix, appGroupIdentifier)" >&2
    return 1 2>/dev/null || exit 1
fi
