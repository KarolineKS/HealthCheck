import AppKit
import SwiftUI

/// `HealthCheck --demo`: walks through the app like a person using it, for screen recordings. It moves the real
/// cursor to each item before opening it, scrolls smoothly and types into the Doc. Nothing is deleted or changed.
@Observable @MainActor
final class DemoDirector {
    static let shared = DemoDirector()
    static let isActive = CommandLine.arguments.contains("--demo")

    /// Where tagged views sit, in window coordinates (top-left origin).
    @ObservationIgnored var frames: [String: CGRect] = [:]
    /// Glossary term to show open.
    var openTerm: String?

    @ObservationIgnored private var started = false
    @ObservationIgnored private weak var window: NSWindow?

    func start(navigation: HealthCheckNavigation, cleanup: CleanupStore) {
        guard Self.isActive, !started else { return }
        started = true
        // Real keys and clicks would change what the recording shows, so the demo ignores them.
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { _ in nil }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Task { await run(navigation, cleanup) }
    }

    /// Drawn cursor, in window coordinates. The real cursor is never touched, so the person can keep using the Mac.
    var cursor: CGPoint?
    /// Bumped on every simulated click, to draw a ripple.
    var clicks = 0
    /// Sample photo folder the photo review opens (never the person's own photos).
    @ObservationIgnored var photoFolder: URL? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--fotos"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }()
    @ObservationIgnored var photoMode: PhotoDuplicatesView.Mode = .exact
    var photoRuns = 0
    @ObservationIgnored var photoBusy = false

    // MARK: Script

    private func run(_ nav: HealthCheckNavigation, _ cleanup: CleanupStore) async {
        try? await Task.sleep(for: .seconds(1.2))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 600 }) else { return }
        self.window = window
        let visible = window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let size = NSSize(width: 1400, height: 860)
        window.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
                        display: true)
        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        TriBrain.shared.warmUp()
        nav.requestedPane = .overview
        // Start only after the first diagnosis finished, so no "examining" placeholder shows up.
        for _ in 0..<120 where CheckupStore.shared.lastRun == nil || CheckupStore.shared.isRunning {
            try? await Task.sleep(for: .seconds(0.5))
        }
        try? await Task.sleep(for: .seconds(1))
        cursor = CGPoint(x: size.width * 0.62, y: size.height * 0.62)
        print("WINDOW \(window.windowNumber)")
        fflush(stdout)
        Task { // cursor track for the editor's camera
            while true {
                if let c = cursor { print("CUR \(Date().timeIntervalSince1970) \(Int(c.x)) \(Int(c.y))") }
                try? await Task.sleep(for: .seconds(1.0 / 30))
            }
        }
        try? await Task.sleep(for: .seconds(2.5)) // the recorder starts here

        // Overview: look at the health score, then the first problem.
        shot("Visão geral", "Uma nota de saúde a partir de disco, memória, temperatura e bateria", width: 1400, focus: CGPoint(x: 700, y: 430))
        await wait(1.6)
        shot(nil, nil, width: 700)
        await move(to: CGPoint(x: 330, y: 175), duration: 1.0)
        await wait(1.3)
        await move(to: CGPoint(x: 620, y: 245), duration: 0.9)
        await wait(1.5)

        // Diagnosis
        shot(nil, nil, width: 900)
        await open(.checkup, nav)
        shot("Diagnóstico", "Cada problema com o motivo e uma ação para resolver", width: 760)
        await wait(2.0)
        await move(to: CGPoint(x: 700, y: 420), duration: 0.9)
        await scroll(by: 220, duration: 1.4)
        await wait(1.4)

        // Cleanup: press "Analisar o Mac" and look at what it found.
        shot(nil, nil, width: 900)
        await open(.cleanup, nav)
        shot("Limpeza", "A análise só lê o disco. Nada é apagado sem confirmação", width: 760)
        await wait(1.4)
        if let button = frames["cleanupScan"] {
            await move(to: CGPoint(x: button.midX, y: button.midY), duration: 0.8)
            await wait(0.2)
            await click()
        }
        Task { await cleanup.scan() }
        await wait(1.2)

        // Repeated photos, from a sample folder.
        if photoFolder != nil, let pick = frames["photoPick"] {
            await move(to: CGPoint(x: pick.midX, y: pick.midY), duration: 0.8)
            await click()
            shot("Fotos repetidas", "Cópias exatas confirmadas por SHA-256", width: 720)
            photoMode = .exact
            photoRuns += 1
            await waitForPhotos()
            await wait(0.6)
            await move(to: CGPoint(x: 760, y: 560), duration: 0.7)
            await scroll(by: 380, duration: 1.8)
            await wait(2.6)
            if let picker = frames["photoMode"] {
                await move(to: CGPoint(x: picker.minX + picker.width * 0.75, y: picker.midY), duration: 0.9)
                await click()
                shot("Fotos parecidas", "Comparação visual com o framework Vision da Apple", width: 720)
                photoMode = .similar
                photoRuns += 1
                await waitForPhotos()
                await wait(0.6)
                await move(to: CGPoint(x: 760, y: 600), duration: 0.7)
                await scroll(by: 300, duration: 1.6)
                await wait(2.6)
            }
        }

        // What the cleanup scan found.
        fast(8)
        for _ in 0..<60 where cleanup.isScanning { await wait(0.5) }
        fast(1)
        shot("O que dá para limpar", "Caches, logs, downloads antigos e projetos parados", width: 820, focus: CGPoint(x: 800, y: 600))
        await scroll(by: 5000, duration: 2.4)
        await wait(2.2)

        // Temperature, part by part
        shot(nil, nil, width: 900)
        await open(.temperature, nav)
        shot("Temperatura", "Sensores do chip lidos direto do SMC, do M1 ao M4", width: 760)
        await wait(2.0)
        await scroll(by: 300, duration: 1.5)
        await wait(1.6)

        // Glossary: open one term
        shot(nil, nil, width: 900)
        await open(.glossary, nav)
        shot("Glossário", "Cada termo técnico explicado em linguagem simples", width: 820)
        await wait(1.2)
        if let tile = frames["term:Swap"] {
            await move(to: CGPoint(x: tile.midX, y: tile.midY), duration: 0.9)
            await click()
        }
        openTerm = "Swap"
        await wait(3.0)
        openTerm = nil
        await wait(0.4)

        // Doc: ask in plain words and wait for the answer
        shot(nil, nil, width: 900)
        await open(.tri, nav)
        shot("Doc, o assistente", "IA local (Qwen3 com MLX) que lê as medições do próprio Mac", width: 900)
        await wait(1.2)
        if let field = frames["docInput"] {
            await move(to: CGPoint(x: field.minX + 60, y: field.midY), duration: 0.8)
            await click()
        }
        let question = "Por que meu Mac está lento?"
        for i in 1...question.count {
            TriInbox.shared.draft = String(question.prefix(i))
            await wait(Double.random(in: 0.05...0.11))
        }
        await wait(0.5)
        TriInbox.shared.draft = nil
        TriInbox.shared.pending = question
        shot(nil, nil, width: 860, focus: CGPoint(x: 820, y: 330))
        await move(to: CGPoint(x: size.width - 160, y: size.height - 160), duration: 1.0)
        fast(2)
        await waitForAnswer(limit: 40)
        fast(1)
        await wait(3.0)
        print("FIM \(Date().timeIntervalSince1970)"); fflush(stdout)
        await wait(1.5)
        NSApp.terminate(nil)
    }

    /// Notes for the video editor: caption, how wide the camera frames (window points) and where (nil follows the cursor).
    private func shot(_ title: String?, _ detail: String?, width: CGFloat, focus: CGPoint? = nil) {
        print("SHOT \(Date().timeIntervalSince1970) \(Int(width)) \(Int(focus?.x ?? -1)) \(Int(focus?.y ?? -1))|\(title ?? "")|\(detail ?? "")")
        fflush(stdout)
    }

    private func fast(_ rate: Double) {
        print("FAST \(Date().timeIntervalSince1970) \(rate)")
        fflush(stdout)
    }

    private func open(_ pane: Pane, _ nav: HealthCheckNavigation) async {
        if let row = frames[pane.rawValue] {
            await move(to: CGPoint(x: row.minX + min(70, row.width / 2), y: row.midY), duration: 0.75)
            await wait(0.15)
            await click()
        }
        nav.requestedPane = pane
        await wait(0.15)
    }

    private func click() async {
        clicks += 1
        await wait(0.18)
    }

    private func waitForPhotos() async {
        await wait(0.8)
        for _ in 0..<60 where photoBusy { await wait(0.25) }
    }

    private func waitForAnswer(limit: Double) async {
        let start = Date()
        try? await Task.sleep(for: .seconds(2))
        while Date().timeIntervalSince(start) < limit {
            if !TriInbox.shared.answering { return }
            try? await Task.sleep(for: .seconds(0.3))
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    // MARK: Cursor and scrolling

    /// Glides the drawn cursor along an eased path; `point` is in window coordinates.
    private func move(to point: CGPoint, duration: Double) async {
        let from = cursor ?? point
        let dx = point.x - from.x, dy = point.y - from.y
        let distance = hypot(dx, dy)
        guard distance > 1 else { return }
        // A hand doesn't move in straight lines: a slight arc, quick start, slow landing, a tiny overshoot.
        let bend = distance * CGFloat.random(in: 0.06...0.14) * (Bool.random() ? 1 : -1)
        let normal = CGPoint(x: -dy / distance, y: dx / distance)
        let overshoot = CGFloat.random(in: 0.01...0.03)
        let time = duration * min(1.2, max(0.55, Double(distance) / 700))
        let steps = max(1, Int(time * 60))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            var k = 1 - pow(1 - t, 3.2)
            k += Double(overshoot) * sin(.pi * min(1, t * 1.15)) * t
            let arc = bend * CGFloat(sin(.pi * t))
            cursor = CGPoint(x: from.x + dx * k + normal.x * arc, y: from.y + dy * k + normal.y * arc)
            try? await Task.sleep(for: .seconds(time / Double(steps)))
        }
        cursor = point
    }

    /// Smoothly scrolls the detail pane's main scroll view.
    private func scroll(by distance: CGFloat, duration: Double) async {
        guard let content = window?.contentView else { return }
        func all(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(all) }
        let detail = all(content)
            .filter { $0.convert($0.bounds, to: nil).minX > 150 && ($0.documentView?.frame.height ?? 0) > $0.bounds.height }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        guard let scrollView = detail else { return }
        let clip = scrollView.contentView
        let start = clip.bounds.origin.y
        let maxY = (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height
        let end = min(maxY, start + distance)
        let steps = max(1, Int(duration * 60))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let k = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: start + (end - start) * CGFloat(k)))
            scrollView.reflectScrolledClipView(clip)
            try? await Task.sleep(for: .seconds(duration / Double(steps)))
        }
    }
}

/// The demo's drawn cursor with a ripple on each click.
struct DemoCursorLayer: View {
    @State private var director = DemoDirector.shared
    @State private var ripple = false

    var body: some View {
        GeometryReader { geometry in
            if let point = director.cursor {
                let origin = geometry.frame(in: .global).origin
                let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
                ZStack(alignment: .topLeading) {
                    Circle()
                        .fill(Color.white.opacity(ripple ? 0 : 0.35))
                        .overlay(Circle().stroke(Color.white.opacity(ripple ? 0 : 0.8), lineWidth: 2))
                        .frame(width: 44, height: 44)
                        .scaleEffect(ripple ? 1.4 : 0.3)
                        .position(local)
                    Image(nsImage: NSCursor.arrow.image)
                        .position(x: local.x + NSCursor.arrow.image.size.width / 2 - NSCursor.arrow.hotSpot.x,
                                  y: local.y + NSCursor.arrow.image.size.height / 2 - NSCursor.arrow.hotSpot.y)
                        .scaleEffect(ripple ? 1 : 1, anchor: .topLeading)
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: director.clicks) { _, _ in
            ripple = false
            withAnimation(.easeOut(duration: 0.45)) { ripple = true }
        }
        .onAppear { ripple = true }
    }
}

extension View {
    /// Records where this view is, so the demo can point the cursor at it. No effect outside `--demo`.
    @ViewBuilder func demoAnchor(_ id: String) -> some View {
        if DemoDirector.isActive {
            background(GeometryReader { geometry in
                Color.clear
                    .onAppear { DemoDirector.shared.frames[id] = geometry.frame(in: .global) }
                    .onChange(of: geometry.frame(in: .global)) { _, frame in DemoDirector.shared.frames[id] = frame }
            })
        } else {
            self
        }
    }
}
