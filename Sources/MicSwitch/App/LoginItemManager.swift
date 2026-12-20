import Foundation
import ServiceManagement

/// Launch-at-login through SMAppService.mainApp. No LaunchAgent plist, no daemon, no admin rights.
@MainActor
enum LoginItemManager {
    enum State: String {
        case enabled, notRegistered, requiresApproval, notFound, unknown
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }

    static func register() throws {
        try SMAppService.mainApp.register()
    }

    static func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Plain-English explanation for `status` and the installer.
    static var explanation: String {
        switch state {
        case .enabled:
            "Enabled. MicSwitch starts automatically when you log in."
        case .notRegistered:
            "Not registered. Run `micswitchctl login register` (or re-run install.sh) to start at login."
        case .requiresApproval:
            "Registered but switched off in System Settings. To turn it back on: System Settings → General → "
                + "Login Items & Extensions → enable MicSwitch. (MicSwitch won't flip this back on by itself.)"
        case .notFound:
            "macOS can't find the app for login registration. Make sure it's installed in ~/Applications and run it once."
        case .unknown:
            "Unknown status reported by macOS."
        }
    }
}
