import AppKit
import SwiftUI

/// `HealthCheck --capturar <pasta> [tela ...]`: draws each screen in an off-screen window and saves a PNG.
/// Used to review the interface without Screen Recording permission.
@MainActor
enum CaptureCLI {
    static var requested: (folder: URL, panes: [Pane], dark: Bool)? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capturar"), i + 1 < args.count else { return nil }
        let names = args.dropFirst(i + 2).filter { !$0.hasPrefix("--") && Int($0) == nil }
        let panes = names.isEmpty ? Pane.allCases : names.compactMap(Pane.init(rawValue:))
        return (URL(fileURLWithPath: args[i + 1], isDirectory: true), panes, args.contains("--escuro"))
    }

    static func run(folder: URL, panes: [Pane], dark: Bool) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let compact = CommandLine.arguments.contains("--compacto")
        // `--segundos 30` keeps a screen up for longer, to measure what it costs.
        let args = CommandLine.arguments
        let wait = args.firstIndex(of: "--segundos").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }
        let width: CGFloat = compact ? 870 : 1180
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let system = SystemMonitor(), processes = ProcessStore(), ports = PortStore()
        let docker = DockerStore(), cleanup = CleanupStore(), navigation = HealthCheckNavigation()
        func root(_ pane: Pane) -> some View {
            ContentView(capturePane: pane)
                .environment(system).environment(processes).environment(ports)
                .environment(docker).environment(cleanup).environment(navigation)
                .frame(width: width, height: 820)
        }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: 820),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root(.overview))
        window.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: .seconds(4))
            for pane in panes {
                window.contentView = NSHostingView(rootView: root(pane))
                try? await Task.sleep(for: .seconds(wait ?? (pane == .checkup || pane == .spaceCheck || pane == .startup || pane == .overview ? 14 : 3)))
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = folder.appendingPathComponent("\(pane.rawValue)\(dark ? "-escuro" : "").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                print("salvo", url.path)
            }
            exit(0)
        }
    }
}
