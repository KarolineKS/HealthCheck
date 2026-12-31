import AppKit
import SwiftUI
import Charts

/// A small panel pinned to the desktop (behind windows, on every Space), like a widget.
@MainActor
final class DesktopWidget {
    static let shared = DesktopWidget()
    private var panel: NSPanel?
    private let key = "desktopWidget"

    var isShown: Bool { UserDefaults.standard.bool(forKey: key) }

    func restore(system: SystemMonitor) {
        if isShown { show(system: system) }
    }

    func set(_ on: Bool, system: SystemMonitor) {
        UserDefaults.standard.set(on, forKey: key)
        on ? show(system: system) : hide()
    }

    private func show(system: SystemMonitor) {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 250, height: 236),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: DesktopWidgetView().environment(system))
        panel.setFrameAutosaveName("HealthCheckDesktopWidget")
        if !panel.setFrameUsingName("HealthCheckDesktopWidget"), let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.maxX - 270, y: frame.maxY - 256))
        }
        panel.orderFront(nil)
        self.panel = panel
    }

    private func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct DesktopWidgetView: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let memory = system.memory
        let disk = system.disk
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 23, height: 23)
                    .accessibilityHidden(true)
                Text("HealthCheck").font(.headline)
                Spacer()
                Text(statusText).font(.caption.weight(.semibold)).foregroundStyle(statusColor)
            }
            row("CPU", Fmt.percent(system.cpu.total), fraction: system.cpu.total / 100, color: Color(hex: 0x2FBF8F))
            row("Memória", Fmt.memory(memory.used), fraction: memory.usedPercent / 100,
                color: memory.pressure == .normal ? Color(hex: 0x8B5CF6) : Color(hex: 0xE5534B),
                note: memory.swapUsed > 1_000_000_000 ? "+\(Fmt.memory(memory.swapUsed)) swap" : nil)
            row("Disco", "\(Fmt.disk(disk.free)) livres",
                fraction: disk.total > 0 ? 1 - Double(disk.free) / Double(disk.total) : 0,
                color: AttentionRules.diskLevel(capacity: disk.total, free: disk.free) != .normal ? Color(hex: 0xE5534B) : Color(hex: 0x38BDF8))
            if let battery = system.battery, let charge = battery.charge {
                row("Bateria", Fmt.percent(charge) + (battery.isCharging == true ? " ⚡︎" : ""), fraction: charge / 100,
                    color: charge < 20 ? Color(hex: 0xE5534B) : Color(hex: 0xE8A33D))
            }
            if system.cpuHistory.count > 2 {
                Chart(system.cpuHistory.filter { $0.value.isFinite }) { s in
                    let y = PlotLayout.scaledValue(s.value, upperBound: 100)
                    AreaMark(x: .value("t", s.date), y: .value("cpu", y))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: 0x2FBF8F).opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("t", s.date), y: .value("cpu", y)).foregroundStyle(Color(hex: 0x2FBF8F))
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .chartYScale(domain: 0...100, range: .plotDimension(padding: 2))
                .chartXScale(range: .plotDimension(padding: 1))
                .chartPlotStyle { $0.clipped() }
                .frame(height: 30)
                .clipped()
            }
        }
        .padding(14)
        .frame(width: 250)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.12)))
        .contextMenu {
            Button("Esconder widget") { DesktopWidget.shared.set(false, system: system) }
        }
    }

    private var statusText: String {
        let disk = system.disk
        if AttentionRules.diskLevel(capacity: disk.total, free: disk.free) != .normal { return "pouco espaço" }
        if system.memory.pressure != .normal { return system.memory.pressure == .critical ? "memória no limite" : "memória apertada" }
        if system.thermal == .serious || system.thermal == .critical { return "quente" }
        return "tudo certo"
    }

    private var statusColor: Color { statusText == "tudo certo" ? Color(hex: 0x2FBF8F) : Color(hex: 0xE8A33D) }

    private func row(_ title: String, _ value: String, fraction: Double, color: Color, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
                Text(value).font(.caption.weight(.semibold)).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 5)
        }
    }
}
