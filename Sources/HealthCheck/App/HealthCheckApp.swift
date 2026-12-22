import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--aviso-de-teste") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { TriWatcher.shared.sendTest() }
        }
        if let capture = CaptureCLI.requested {
            NSApp.setActivationPolicy(.accessory)
            NSApp.windows.forEach { $0.orderOut(nil) }
            CaptureCLI.run(folder: capture.folder, panes: capture.panes, dark: capture.dark)
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        AppUpdater.shared.start()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true else { return }
            MainActor.assumeIsolated { AppDelegate.mainWindowClosed() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true else { return }
            MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.regular) }
        }
    }

    /// Closing the window: if the menu bar icon is on, HealthCheck leaves the Dock and keeps watching from the menu bar
    /// (Doc's alerts keep working). If the icon is off, closing the window quits for real.
    @MainActor static func mainWindowClosed() {
        let menuBar = UserDefaults.standard.object(forKey: "showMenuBarExtra") as? Bool ?? true
        if menuBar {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            SystemMonitor.current?.saveHistory()
            TriBrain.requestGPU(false)
        }
    }
}

@main
enum Main {
    static func main() {
        // Before anything reads preferences or history: the stores do it as soon as the app struct is created.
        LegacyMigration.runIfNeeded()
        HealthCheckApp.main()
    }
}

struct HealthCheckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var system = SystemMonitor()
    @State private var processes = ProcessStore()
    @State private var ports = PortStore()
    @State private var docker = DockerStore()
    @State private var cleanup = CleanupStore()
    @State private var navigation = HealthCheckNavigation()
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    init() {
        // Network ports and Docker show up in the sidebar by default only for people who have developer tools.
        let developer = ["/Applications/Docker.app", "/opt/homebrew/bin/docker", "/usr/local/bin/docker", "/Applications/Xcode.app"]
            .contains { FileManager.default.fileExists(atPath: $0) }
        UserDefaults.standard.register(defaults: ["showDeveloperTools": developer])
        if CommandLine.arguments.contains("--diagnostico") { DiagnosticsCLI.run() }
        if CommandLine.arguments.contains("--testar-aviso") { NotificationProbe.run() }
        if let questions = DocCLI.requested { DocCLI.run(questions) }
        if CommandLine.arguments.contains("--mcp") { MCPServer.run() }
    }

    var body: some Scene {
        Window("HealthCheck", id: "main") {
            ContentView()
                .environment(system)
                .environment(processes)
                .environment(ports)
                .environment(docker)
                .environment(cleanup)
                .environment(navigation)
                .frame(minWidth: 870, minHeight: 590)
        }
        .defaultSize(width: 1120, height: 750)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                if AppUpdater.shared.isAvailable {
                    Button("Procurar atualizações…") { AppUpdater.shared.check() }
                        .disabled(!AppUpdater.shared.canCheck)
                }
            }
            CommandGroup(replacing: .help) {
                Button("Glossário") { navigation.requestedPane = .glossary }
                Button("Perguntar ao Doc") { navigation.requestedPane = .tri }
                if let url = Feedback.url() { Link("Enviar feedback…", destination: url) }
                Divider()
                Button("Ver as boas-vindas de novo") { UserDefaults.standard.set(false, forKey: "welcomeSeen") }
            }
            CommandGroup(replacing: .appTermination) {
                Button("Sair do HealthCheck") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarPanel(navigation: navigation)
                .environment(system)
                .environment(processes)
                .environment(ports)
        } label: {
            MenuBarLabel(navigation: navigation)
                .environment(system).environment(processes).environment(docker).environment(cleanup)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(system)
        }
    }
}
