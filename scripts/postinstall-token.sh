#!/bin/zsh
# ------------------------------------------------------------------
# postinstall-token.sh — Write the Vestaboard API token to the App
# Group shared container for the logged-in user.
#
# Intended to be run as an MDM (JAMF / Intune / Kandji / etc.) post-install
# script. The API token is passed as the 4th positional argument, matching
# the way JAMF supplies parameters to post-install scripts.
#
# Usage (MDM):
#   Parameter 4 = Vestaboard Cloud API token
#
# Usage (manual):
#   sudo ./scripts/postinstall-token.sh "" "" "" "<API_TOKEN>"
# ------------------------------------------------------------------

# Ensure an API key is provided
if [[ -z "$4" ]]; then
    echo "Error: No API key provided."
    exit 1
fi

# Resolve the repo root and load brand values from branding.yml.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/branding.sh
source "${SCRIPT_DIR}/lib/branding.sh"

# Resolve the logged-in user and their home directory
CURRENT_USER=$(stat -f "%Su" /dev/console)
USER_HOME=$(dscl . -read /Users/"$CURRENT_USER" NFSHomeDirectory | awk '{print $2}')

# App Group shared container — matches FileManager.containerURL(forSecurityApplicationGroupIdentifier:)
TOKEN_DIR="$USER_HOME/Library/Group Containers/${APP_GROUP_IDENTIFIER}"
TOKEN_FILE="$TOKEN_DIR/api_token"

# Ensure the container directory exists
if [[ ! -d "$TOKEN_DIR" ]]; then
    sudo -u "$CURRENT_USER" mkdir -p "$TOKEN_DIR"
fi

# Write the API token atomically
TMPFILE=$(mktemp "$TOKEN_DIR/.api_token.XXXXXX")
echo -n "$4" > "$TMPFILE"
mv "$TMPFILE" "$TOKEN_FILE"
chown "$CURRENT_USER" "$TOKEN_FILE"
chmod 600 "$TOKEN_FILE"

# Verify
if [[ -f "$TOKEN_FILE" ]] && [[ -s "$TOKEN_FILE" ]]; then
    echo "Vestaboard API token written to $TOKEN_FILE for user $CURRENT_USER."
else
    echo "Error: Failed to write Vestaboard API token."
    exit 1
fi

exit 0
