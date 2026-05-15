# Splitflap

A macOS app and WidgetKit extension that displays your [Vestaboard](https://www.vestaboard.com/) split-flap message on your desktop, with a live-animated preview, message history, procedural split-flap audio, and an optional compose panel.

## Screenshots

| Widget (Vibrant / Liquid Glass) | App (Full Color) |
|---|---|
| ![Widget vibrant](docs/widget-vibrant.png) | ![App full color](docs/widget-vibrant-glass.png) |

| Freeform Compose | Message Info |
|---|---|
| ![Freeform compose](docs/app-fullcolor.png) | ![Message info](docs/app-fullcolor-art.png) |

## Overview

Three targets:

- **Splitflap** — Companion app with an animated board preview, click-to-refresh, message-history browsing, procedural split-flap audio, and an optional compose panel (four modes: Auto-Format, Code Matrix, Freeform, Cursor).
- **SplitflapExtension** — A WidgetKit extension supporting `systemExtraLarge` that displays the current board. Falls back to its own 15-minute refresh when the app and poller aren't running.
- **VestaboardPoller** — A lightweight command-line tool run by a launchd Launch Agent every 2.5 minutes. Fetches the current board from the API and writes the cache plus message history to the App Group shared container. Runs independently of the app and widget.

All targets share code under `Shared/` (API client, board rendering, data models, audio, branding).

### API Integration

The app reads from the [Vestaboard Cloud API](https://cloud.vestaboard.com/) using an `X-Vestaboard-Token` header. The token is stored as a plain file (`api_token`) in the App Group shared container (`~/Library/Group Containers/<appGroupIdentifier>/`), accessible to the app, widget extension, and poller. The container path is derived from `branding.yml`.

For managed deployments, use the `scripts/postinstall-token.sh` post-install script to provision the token — see [Managed Deployment](docs/managed-deployment.md).

## Quickstart

```sh
git clone https://github.com/sunderhaus/splitflap.git
cd splitflap

# 1. (Optional) Edit branding.yml if you're forking with your own identity.
$EDITOR branding.yml

# 2. Configure signing for your Apple Developer team.
cp signing.env.example signing.env
$EDITOR signing.env   # set DEVELOPMENT_TEAM and (for pkg builds) INSTALLER_IDENTITY

# 3. (Optional) Configure runtime values like your API token.
cp .env.example .env
$EDITOR .env

# 4. Apply branding (regenerates Branding.swift, project.yml, the poller
#    plist) and generate the Xcode project.
task brand

# 5. Build.
task build:app
```

Then open `Splitflap.xcodeproj` (or whatever `<appName>.xcodeproj` your branding produced) in Xcode.

If you don't have [Task](https://taskfile.dev), the equivalent commands are `bash scripts/apply-branding.sh && xcodegen generate && xcodebuild build -project Splitflap.xcodeproj -scheme Splitflap`.

## Configuration

### `branding.yml`

The single source of truth for the app's brand identity. Edit this file and run `task brand` to apply changes throughout the project.

| Key | Default | What it controls |
|---|---|---|
| `appName` | `Splitflap` | Display name shown in the app menu, Dock, About dialog, and footer steady-state label. Also drives the target directory names and `.xcodeproj` name. |
| `bundleIdPrefix` | `com.sunderhaus.splitflap` | Reverse-DNS prefix for every target's bundle identifier. Targets append `.widget`, `.poller`. Also the preference domain for `WriteEnabled` and the launchd Label. |
| `appGroupIdentifier` | `group.com.sunderhaus.splitflap` | App Group shared by the app, widget, and poller for IPC and shared storage. |
| `logSubsystemPrefix` | `com.sunderhaus.splitflap` | `os.Logger` subsystem prefix for unified logging. |
| `coBrandPrimary` | (empty) | Optional. When set, the footer fades between `appName` (steady) and `{coBrandPrimary} × {coBrandSecondary}` (during loading). Leave empty to just pulse `appName` during loads. |
| `coBrandSeparator` | `×` | Separator between the two co-brand parties. Only used if `coBrandPrimary` is set. |
| `coBrandSecondary` | `Vestaboard` | Secondary co-brand party. Only used if `coBrandPrimary` is set. |

After editing `branding.yml`, run `task brand` to regenerate the derived files (`Shared/Branding.swift`, `project.yml`, the launchd plist) and the Xcode project. Other brand-derived files (`Taskfile.yml`, `scripts/build-pkg.sh`, `scripts/postinstall-token.sh`) read `branding.yml` directly at run time, so they don't need regeneration.

### `signing.env`

Apple Developer signing identities. Required for `task build:pkg`; optional for `task build:app` (Xcode's automatic signing picks your selected team if unset).

```sh
export DEVELOPMENT_TEAM="ABCDEF1234"
export INSTALLER_IDENTITY="3rd Party Mac Developer Installer: Your Name (ABCDEF1234)"
```

`signing.env` is gitignored. To create one for the first time: `cp signing.env.example signing.env`.

### `.env`

Optional runtime values used by tasks: `VESTABOARD_API_TOKEN` for `task load:token`, and CSR fields for `task generate:csr`. Also gitignored.

## Features

### Sound Effects

The app produces audio feedback synchronized with the split-flap animation.

**Flap clicks** — Each flap state change triggers a short procedurally-synthesized pink-noise burst (~45 ms, exponential decay). Multiple buffer variations with randomized decay rates prevent a machine-gun feel. During mass board transitions, a frame-skip throttle (~67 ms cadence) keeps clicks mechanical and distinct rather than blurring into continuous noise.

**Pre-transition chime** — Before a full board transition begins, a two-strike bell chime plays (Bb4 struck twice, 150 ms apart) with three harmonics per strike for a rich, metallic resonance. A 500 ms lead time is added to cell stagger delays so the chime rings before any flaps start moving.

**Sound modes** — Three states, cycled via the footer speaker button or `Cmd+S`:

- **Chime & Flap** (`speaker.wave.2`) — Full sound.
- **Chime Only** (`speaker.wave.1`) — Pre-transition chime, no flap clicks.
- **Muted** (`speaker.slash`) — All sound off.

The selected mode is persisted to the App Group shared container (`sound_mode.json`).

### Message Composition

Composing and sending messages to the Vestaboard Cloud API is **disabled by default**. Enable it via a managed preference — see [Managed Deployment](docs/managed-deployment.md). For local development:

```sh
defaults write com.sunderhaus.splitflap WriteEnabled -bool true   # (use your configured bundleIdPrefix)
```

Once enabled, `Cmd+N` opens the compose panel with four modes:

- **Auto-Format** — Type plain text; the Vestaboard format API converts it to a board layout with a live preview.
- **Code Matrix** — Paste raw character codes (comma/space separated, newlines for rows) for immediate preview.
- **Freeform** — Select a character from a picker, then click cells on the board to paint them.
- **Cursor** — Click a cell to place a typing cursor and type directly. Supports word-jump nav (`⌥+←/→`), word delete (`⌥+⌫`/`⌥+⌦`), Home/End and `⌘+←/→` row jumps, and Tab to cycle color chips on the current cell.

Sent messages are recorded in the message history with a "Sent from this device" attribution visible in the info popover.

### Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Cmd+N` | New message (requires write access) |
| `Cmd+1` / `Cmd+2` / `Cmd+3` / `Cmd+4` | Switch compose mode (Auto-Format / Code Matrix / Freeform / Cursor) |
| `Cmd+T` | Toggle manual mode |
| `Cmd+S` | Cycle sound mode |
| `U` | Manual refresh |
| `←` / `→` | Browse message history |
| `Esc` | Cancel compose, return to current, or deselect cursor |

## Task Runner

Common workflows are available as `task` commands. The full list:

| Task | Description |
|---|---|
| `task brand` | Apply `branding.yml` (regenerate Branding.swift, project.yml, poller plist) and refresh the Xcode project |
| `task generate:project` | Regenerate the `.xcodeproj` from `project.yml` |
| `task build:app` | Build the app and VestaboardPoller (Debug) |
| `task build:pkg` | Build and sign the distribution `.pkg` for managed deployment |
| `task generate:csr` | Generate a CSR and import the private key into the login keychain |
| `task load:token` | Write `VESTABOARD_API_TOKEN` from `.env` into the App Group container |
| `task remove:token` | Remove the API token from the App Group container |
| `task list:agents` | List installed and loaded poller LaunchAgent entries |
| `task clean:agents` | Unload and remove poller LaunchAgent plists |
| `task clean:pkg` | Remove the installed app, LaunchAgent, and pkg receipts |

## Requirements

- macOS 26.0+
- Xcode (with command-line tools)
- Swift 6.2
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- [Task](https://taskfile.dev) (`brew install go-task`) — optional but recommended

## Building & Signing

### Keychain Prerequisites

For `task build:app` (development builds), an **Apple Development** certificate is sufficient.

For `task build:pkg` (signed distribution), both certificates must be in the login keychain:

1. **Apple Development** — Signs the `.app` bundle. Xcode's automatic signing picks the team you've selected in **Xcode → Settings → Accounts**, or the team you set via `DEVELOPMENT_TEAM` in `signing.env`.
2. **3rd Party Mac Developer Installer** — Signs the `.pkg` installer. Reference it by name via `INSTALLER_IDENTITY` in `signing.env`.

Verify with:

```sh
security find-identity -v | grep -E "Apple Development|Mac Developer Installer"
```

To generate a new CSR for the Apple Developer portal:

```sh
task generate:csr
```

### Running the .pkg Build

```sh
task build:pkg
```

The script will:

1. Apply branding and generate the Xcode project.
2. Build a Release configuration with `xcodebuild`.
3. Embed the poller into `<AppName>.app/Contents/Helpers/`.
4. Generate a component plist with `BundleIsRelocatable = false` (so the installer always places the app at `INSTALL_PATH` rather than relocating).
5. Package the `.app` and the launchd plist into a signed distribution `.pkg` via `pkgbuild` + `productbuild`.

Output: `build/pkg/<AppName>-<version>.pkg`.

### Environment Variable Overrides

| Variable | Default | Description |
|---|---|---|
| `SIGNING_IDENTITY` | `Apple Development` | Code-signing identity for the app |
| `INSTALLER_IDENTITY` | _(required for pkg builds)_ | Signing identity for the `.pkg` |
| `DEVELOPMENT_TEAM` | _(automatic if unset)_ | Apple Developer team ID |
| `INSTALL_PATH` | `/Applications` | Target install location on end-user machines |
| `VERSION` | Read from `<AppName>/Info.plist` | Version string embedded in the `.pkg` |

### Deployment Notes

The resulting `.pkg` is signed for **managed deployment** (MDM-pushed installs). Managed devices bypass Gatekeeper, so the Apple Development app signature is sufficient. For distribution outside of MDM (direct download), you'd need **Developer ID Application** and **Developer ID Installer** certificates plus Apple notarization.

## Managed Deployment

See [docs/managed-deployment.md](docs/managed-deployment.md) for example configuration profiles (JAMF, generic `.mobileconfig`) that enable write access on managed installations, and details on deploying the API token via `scripts/postinstall-token.sh`.

## VestaboardPoller (Launch Agent)

The poller runs as a macOS Launch Agent via `launchd`. A plist is generated at `scripts/<bundleIdPrefix>.poller.plist` by `task brand`.

### Installing for Development

The plist must point to the built binary. For local development, install a copy that references your DerivedData build:

```sh
# Find the built binary
BINARY=$(find ~/Library/Developer/Xcode/DerivedData -name "VestaboardPoller" -type f -not -path "*/Intermediates/*" | head -1)

# Install the plist with the correct path, using your configured branding values.
BUNDLE_PREFIX=$(awk -F'[: ]+' '/^bundleIdPrefix:/ {print $2; exit}' branding.yml | tr -d '"')
APP_NAME=$(awk -F'[: ]+' '/^appName:/ {print $2; exit}' branding.yml | tr -d '"')
sed "s|/Applications/${APP_NAME}.app/Contents/Helpers/VestaboardPoller|$BINARY|" \
  scripts/${BUNDLE_PREFIX}.poller.plist > ~/Library/LaunchAgents/${BUNDLE_PREFIX}.poller.plist
```

### Loading / Unloading

```sh
task list:agents    # List installed plists and loaded services
task clean:agents   # Unload and remove plists
```

Or using launchctl directly (substitute your `bundleIdPrefix`):

```sh
launchctl load   ~/Library/LaunchAgents/com.sunderhaus.splitflap.poller.plist
launchctl unload ~/Library/LaunchAgents/com.sunderhaus.splitflap.poller.plist
launchctl list   | grep splitflap
```

### Viewing Logs

The poller logs to the macOS unified log under subsystem `<logSubsystemPrefix>.poller`:

```sh
sudo log show --predicate 'subsystem == "com.sunderhaus.splitflap.poller"' \
  --last 10m --style compact --info

sudo log stream --predicate 'subsystem == "com.sunderhaus.splitflap.poller"' --info
```

The `--info` flag is required — without it, default `info`-level messages are filtered out. Stdout/stderr are also written to `/tmp/vestaboard-poller.log` and `/tmp/vestaboard-poller.err` as a fallback.

### Production Deployment

For managed deployment, `task build:pkg` produces a `.pkg` that:

1. Installs `<AppName>.app` to `/Applications/` with the poller binary embedded at `<AppName>.app/Contents/Helpers/VestaboardPoller`.
2. Installs `<bundleIdPrefix>.poller.plist` to `/Library/LaunchAgents/`.

## Project Structure

```
.
├── branding.yml                 # Brand identity (single source of truth)
├── project.yml                  # XcodeGen project definition (generated from branding.yml)
├── Taskfile.yml                 # Task runner workflows
├── Splitflap/                   # Companion app target (directory name follows appName)
│   ├── SplitflapApp.swift       # App entry point
│   ├── ContentView.swift        # Main board preview UI
│   ├── HeaderView.swift         # History navigation header
│   ├── BoardInteractionOverlay.swift
│   ├── ComposePanel.swift       # Message composition panel (4 modes)
│   ├── CursorOverlay.swift      # Cursor-mode keyboard/click overlay
│   ├── FreeformOverlay.swift    # Click-to-assign overlay for freeform mode
│   ├── ShakeModifier.swift      # Invalid-input red-shake feedback
│   ├── FlapSound.swift          # Procedural audio engine (clicks + chime)
│   ├── Splitflap.entitlements
│   └── Info.plist
├── SplitflapExtension/          # WidgetKit extension target
│   ├── SplitflapWidget.swift
│   ├── SplitflapExtension.entitlements
│   └── Info.plist
├── VestaboardPoller/            # Background polling tool target
│   ├── Poller.swift             # Entry point (launchd agent)
│   └── VestaboardPoller.entitlements
├── Shared/                      # Code shared between targets
│   ├── Branding.swift           # Brand constants (generated from branding.yml)
│   ├── BoardModel.swift         # Data models and API response types
│   ├── BoardView.swift          # Board rendering view
│   ├── BoardAnimator.swift      # Split-flap animation engine
│   ├── AnimatedBoardView.swift  # Canvas-based animated board
│   ├── CharacterCodeMap.swift   # Vestaboard character code lookup
│   ├── FlapSequence.swift       # Character strip ordering
│   ├── MessageHistory.swift     # Message history storage (7-day rolling)
│   ├── FooterView.swift         # Branding footer + window drag + sound toggle
│   ├── SoundMode.swift          # Three-state sound mode enum
│   ├── VestaboardClient.swift   # API client, token, and cache storage
│   ├── AppConfiguration.swift   # Managed-preference reader (WriteEnabled)
│   ├── BoardImageRenderer.swift # CGImage renderer for widget
│   └── Assets.xcassets          # App icons
├── docs/
│   ├── widget-data-flow.md      # Data flow diagram
│   └── managed-deployment.md    # MDM configuration-profile examples
└── scripts/
    ├── apply-branding.sh        # Regenerate Branding.swift, project.yml, poller plist
    ├── build-pkg.sh             # Signed .pkg build script
    ├── postinstall-token.sh     # MDM post-install script for API-token provisioning
    ├── com.sunderhaus.splitflap.poller.plist  # launchd Launch Agent (generated)
    └── lib/branding.sh          # Shell helper exposing branding.yml as env vars
```

## License

_License not yet selected. Add a `LICENSE` file before publishing._
