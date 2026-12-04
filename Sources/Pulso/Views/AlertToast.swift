import AppKit
import SwiftUI

/// Doc's own alert banner, used when macOS doesn't let the app post notifications (for example while the app is
/// signed only on this Mac). Looks like a notification in the top-right corner, plays a sound, and opens Doc on click.
@MainActor
enum AlertToast {
    private static var panels: [NSPanel] = []

    static func show(title: String, body: String, onOpen: @escaping () -> Void) {
        guard let screen = NSScreen.main else { return }
        // Margin around the card so the close button can sit on its corner without being cut off.
        let size = NSSize(width: ToastView.width + ToastView.margin * 2, height: ToastView.height + ToastView.margin * 2)
        let index = panels.count
        let frame = screen.visibleFrame
        let origin = NSPoint(x: frame.maxX - size.width - 6, y: frame.maxY - size.height - 2 - CGFloat(index) * (ToastView.height + 10))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { if panel.isVisible { close() } }
    }
}

private struct ToastView: View {
    static let width: CGFloat = 370, height: CGFloat = 104, margin: CGFloat = 10
    let title: String
    let message: String
    let open: () -> Void
    let dismiss: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DocMascot()
                .frame(width: 30, height: 30)
                .padding(4)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(message).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .overlay(alignment: .topLeading) {
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .offset(x: -7, y: -7)
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel("Fechar aviso")
        }
        .onHover { hovering = $0 }
        .padding(Self.margin)
    }
}
