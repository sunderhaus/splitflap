# Managed Deployment — Write Access

The app checks a managed preference to determine whether message composition features (**New Message** / **Cmd+N**) are available on a given installation.

The example below uses **JAMF Pro**, but the underlying mechanism is just a standard macOS configuration profile targeting the app's preference domain — it works identically with Intune, Kandji, Mosyle, Workspace ONE, or any other MDM that can push a `.mobileconfig`.

## Preference Key

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| `WriteEnabled` | Boolean | `false` | When `true`, the app shows the **New Message** menu item and allows composing / sending messages to the Vestaboard Cloud API. |

**Domain:** the app's bundle identifier, i.e. the value of `bundleIdPrefix` in [`branding.yml`](../branding.yml). For the default Splitflap branding this is `com.sunderhaus.splitflap`.

## Deploying via JAMF Pro

1. Navigate to **Computers → Configuration Profiles → New**.
2. Add a **Custom Settings** payload (or use the **Application & Custom Settings** payload type).
3. Set the **Preference Domain** to your bundle ID (`com.sunderhaus.splitflap` for the default branding).
4. Upload or paste the following property list:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>WriteEnabled</key>
    <true/>
</dict>
</plist>
```

5. Scope the profile to the computers (or smart groups) that should have write access.
6. Save and deploy.

## Verification

On a managed Mac, confirm the preference is active (replace `com.sunderhaus.splitflap` with your configured bundle ID):

```sh
defaults read com.sunderhaus.splitflap WriteEnabled
# Expected output: 1
```

If the profile has not been deployed (or has been removed), the command returns an error and the app defaults to read-only mode.

## Sample `.mobileconfig`

For testing outside of an MDM, you can install a profile manually. Replace the bundle-ID strings with your configured value.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>PayloadContent</key>
    <array>
        <dict>
            <key>PayloadType</key>
            <string>com.sunderhaus.splitflap</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
            <key>PayloadIdentifier</key>
            <string>com.sunderhaus.splitflap.write-access</string>
            <key>PayloadUUID</key>
            <string>A1B2C3D4-E5F6-7890-ABCD-EF1234567890</string>
            <key>WriteEnabled</key>
            <true/>
        </dict>
    </array>
    <key>PayloadDisplayName</key>
    <string>Splitflap — Write Access</string>
    <key>PayloadIdentifier</key>
    <string>com.sunderhaus.splitflap.profile.write-access</string>
    <key>PayloadType</key>
    <string>Configuration</string>
    <key>PayloadUUID</key>
    <string>F1E2D3C4-B5A6-7890-1234-567890ABCDEF</string>
    <key>PayloadVersion</key>
    <integer>1</integer>
</dict>
</plist>
```

## API Token Deployment

The Vestaboard Cloud API token can be deployed alongside the configuration profile. See [`scripts/postinstall-token.sh`](../scripts/postinstall-token.sh) for an MDM post-install script that writes the token into the App Group shared container for the logged-in user (the script reads the App Group identifier from `branding.yml`, so it stays in sync with your branding).
