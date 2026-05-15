import Foundation
import Observation

/// Reads managed preferences for the app.
///
/// Any MDM (JAMF, Intune, Kandji, Mosyle, …) can deploy a configuration
/// profile targeting the app's bundle-ID domain (`Branding.bundleIdPrefix`)
/// to set `WriteEnabled = true`. Without the profile the key is absent and
/// defaults to `false`, meaning composition features are hidden. See
/// `docs/managed-deployment.md` for an example profile.
@MainActor
@Observable
final class AppConfiguration {

    /// Shared singleton — safe to reference from any view.
    static let shared = AppConfiguration()

    /// Whether the current installation is allowed to compose and send messages.
    private(set) var isWriteEnabled: Bool

    // MARK: - KVO observation

    private var observation: NSKeyValueObservation?
    private nonisolated static let key = "WriteEnabled"

    private init() {
        let key = Self.key
        isWriteEnabled = UserDefaults.standard.bool(forKey: key)

        // Re-read whenever the defaults domain changes (e.g. MDM pushes a
        // new configuration profile while the app is running).
        observation = UserDefaults.standard.observe(
            \.self,  // fires on any key change; filter below
            options: [.new]
        ) { [weak self] defaults, _ in
            let newValue = defaults.bool(forKey: key)
            Task { @MainActor in
                if self?.isWriteEnabled != newValue {
                    self?.isWriteEnabled = newValue
                }
            }
        }
    }
}
