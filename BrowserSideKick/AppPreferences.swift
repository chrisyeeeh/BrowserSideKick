import AppKit
import ServiceManagement

/// App-level preferences: Dock icon and opening at login.
@Observable
final class AppPreferences {
    /// Shows the app in the Dock and the ⌘-Tab switcher (it always has a menu bar icon).
    var showInDock = UserDefaults.standard.bool(forKey: "showInDock") {
        didSet {
            UserDefaults.standard.set(showInDock, forKey: "showInDock")
            applyDockPolicy()
        }
    }

    /// Whether the app is registered to open at login, and whether macOS still wants approval.
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    var loginError: String?

    var onboardingDone: Bool {
        get { UserDefaults.standard.bool(forKey: "onboardingDone") }
        set { UserDefaults.standard.set(newValue, forKey: "onboardingDone") }
    }

    func applyDockPolicy() {
        let keyWindow = NSApp.keyWindow
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        // Switching to .accessory hides the app's windows; bring the one in use back.
        if let keyWindow {
            DispatchQueue.main.async {
                NSApp.activate()
                keyWindow.makeKeyAndOrderFront(nil)
            }
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        refreshLoginStatus()
    }

    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        loginNeedsApproval = status == .requiresApproval
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
