import Foundation

/// Brand identity values consumed at runtime by the app, widget, and poller.
///
/// This file is generated from `branding.yml` by `scripts/apply-branding.sh`
/// (invoked via `task brand`). Do not edit by hand — edit branding.yml and
/// regenerate. The file is committed so that opening the Xcode project
/// without first running `task brand` still builds with the repo's default
/// branding.
enum Branding {
    /// Product display name. Used in the app menu, About dialog, footer
    /// steady-state label, and WidgetKit display name.
    static let appName = "Splitflap"

    /// Reverse-DNS prefix shared by every target's bundle identifier.
    /// Targets append `.widget`, `.poller`, etc.
    static let bundleIdPrefix = "com.sunderhaus.splitflap"

    /// App Group identifier shared by the app, widget extension, and poller
    /// for IPC and shared storage.
    static let appGroupIdentifier = "group.com.sunderhaus.splitflap"

    /// `os.Logger` subsystem prefix. Categories append `.poller`, `.widget`,
    /// etc., to namespace unified-log entries.
    static let logSubsystemPrefix = "com.sunderhaus.splitflap"

    /// Optional co-brand shown in the footer during loading. When non-nil,
    /// the footer fades from `appName` to "{coBrandPrimary} × {coBrandSecondary}"
    /// while a refresh is in flight. When nil, the footer simply pulses
    /// `appName` during loads.
    static let coBrandPrimary: String? = nil

    /// Separator between the co-brand parties. Only used when `coBrandPrimary`
    /// is non-nil.
    static let coBrandSeparator = "×"

    /// The secondary party in the co-brand. Only used when `coBrandPrimary`
    /// is non-nil.
    static let coBrandSecondary = "Vestaboard"
}
