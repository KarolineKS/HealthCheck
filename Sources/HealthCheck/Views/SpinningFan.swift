import AppKit
import SwiftUI

/// The fan symbol turning. Core Animation does it on the graphics side: the same thing as a SwiftUI animation that
/// never ends redraws the whole window at every frame, and a health app must not be what's using the processor.
struct SpinningFan: NSViewRepresentable {
    /// nil: standing still.
    let secondsPerTurn: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> FanView { FanView() }
    func updateNSView(_ view: FanView, context: Context) { view.spin(reduceMotion ? nil : secondsPerTurn) }

    final class FanView: NSView {
        private let fan = CALayer()
        private var turn: Double?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            fan.contentsGravity = .resizeAspect
            layer?.addSublayer(fan)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fan.bounds = CGRect(origin: .zero, size: bounds.size)
            fan.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
            draw()
        }

        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); draw() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let current = turn
            turn = nil
            spin(current) // animations are dropped when the view leaves the window
        }

        private func draw() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let look = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor]))
                guard let image = NSImage(systemSymbolName: "fan", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
                let scale = window?.backingScaleFactor ?? 2
                fan.contentsScale = scale
                fan.contents = image.layerContents(forContentsScale: scale)
            }
        }

        func spin(_ seconds: Double?) {
            // Small speed changes don't restart the turn, which would make it jump.
            if let seconds, let turn, abs(seconds - turn) < 0.15 { return }
            guard seconds != turn else { return }
            turn = seconds
            fan.removeAnimation(forKey: "spin")
            guard let seconds else { return }
            let animation = CABasicAnimation(keyPath: "transform.rotation.z")
            animation.byValue = -2 * Double.pi
            animation.duration = seconds
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            fan.add(animation, forKey: "spin")
        }
    }
}
