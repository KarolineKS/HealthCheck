import AppKit
import SwiftUI

/// Doc's own alert banner, used when macOS doesn't let the app post notifications (for example while the app is
/// signed only on this Mac). Looks like a notification in the top-right corner, plays a sound, and opens Doc on click.
@MainActor
enum AlertToast {
    private static var panels: [NSPanel] = []

    static func show(title: String, body: String, onOpen: @escaping () -> Void) {
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 360, height: 92)
        let index = panels.count
        let frame = screen.visibleFrame
        let origin = NSPoint(x: frame.maxX - size.width - 16, y: frame.maxY - size.height - 12 - CGFloat(index) * (size.height + 10))
        let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        func close() {
            panel.orderOut(nil)
            panels.removeAll { $0 === panel }
        }
        panel.contentView = NSHostingView(rootView: ToastView(title: title, message: body,
                                                              open: { close(); onOpen() }, dismiss: close))
        panels.append(panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        NSSound(named: "Glass")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { if panel.isVisible { close() } }
    }
}

private struct ToastView: View {
    let title: String
    let message: String
    let open: () -> Void
    let dismiss: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "stethoscope")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.52), Color(red: 0.09, green: 0.42, blue: 0.40)],
                                           startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(message).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 360, height: 92, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
        .overlay(alignment: .topLeading) {
            if hovering {
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).offset(x: -6, y: -6).accessibilityLabel("Fechar aviso")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
    }
}
