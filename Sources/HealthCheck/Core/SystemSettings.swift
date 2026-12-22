import AppKit

/// Privacy pages of System Settings the app sends people to.
enum SystemSettings: String {
    case automation = "Privacy_Automation"
    case fullDiskAccess = "Privacy_AllFiles"

    static func open(_ page: SystemSettings) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page.rawValue)") else { return }
        NSWorkspace.shared.open(url)
    }
}
