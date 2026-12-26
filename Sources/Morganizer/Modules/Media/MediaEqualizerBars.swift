import AppKit
import QuartzCore
import SwiftUI

enum MediaEqualizerCoreAnimation {
    static let animationKey = "equalizer.barHeight"
    static let barCount = 3
    static let barWidth: CGFloat = 2.5
    static let spacing: CGFloat = 2
    static let canvasSize = CGSize(width: 14, height: 14)
    static let minHeight: CGFloat = 5
    static let maxHeight: CGFloat = 13
    static let reducedMotionHeights: [CGFloat] = [7, 11, 8]
    static let durations: [CFTimeInterval] = [0.42, 0.55, 0.48]
    static let timeOffsets: [CFTimeInterval] = [0, 0.14, 0.27]

    static func makeBarLayers() -> [CALayer] {
        (0..<barCount).map { _ in
            let layer = CALayer()
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.bounds = CGRect(x: 0, y: 0, width: barWidth, height: minHeight)
            layer.cornerRadius = barWidth / 2
            layer.backgroundColor = NSColor.white.withAlphaComponent(0.86).cgColor
            layer.masksToBounds = true
            return layer
        }
    }

    static func heightAnimation(index: Int) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "bounds.size.height")
        animation.fromValue = minHeight
        animation.toValue = maxHeight
        animation.duration = durations[index]
        animation.timeOffset = timeOffsets[index]
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        return animation
    }

    static func layout(_ layers: [CALayer], in bounds: CGRect) {
        let totalWidth = barWidth * CGFloat(barCount) + spacing * CGFloat(barCount - 1)
        let originX = bounds.minX + (bounds.width - totalWidth) / 2
        let centerY = bounds.midY
        for (index, layer) in layers.enumerated() {
            let x = originX + CGFloat(index) * (barWidth + spacing) + barWidth / 2
            layer.position = CGPoint(x: x, y: centerY)
        }
    }

    static func apply(to layers: [CALayer], reduceMotion: Bool) {
        for (index, layer) in layers.enumerated() {
            layer.removeAnimation(forKey: animationKey)
            if reduceMotion {
                layer.bounds = CGRect(
                    x: 0, y: 0, width: barWidth, height: reducedMotionHeights[index]
                )
            } else {
                layer.bounds = CGRect(x: 0, y: 0, width: barWidth, height: minHeight)
                layer.add(heightAnimation(index: index), forKey: animationKey)
            }
        }
    }
}

final class MediaEqualizerNSView: NSView {
    private(set) var barLayers: [CALayer] = []
    var reduceMotion = false {
        didSet {
            guard oldValue != reduceMotion else { return }
            applyAnimation()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityLabel("Playing")
        barLayers = MediaEqualizerCoreAnimation.makeBarLayers()
        barLayers.forEach { layer?.addSublayer($0) }
        applyAnimation()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: MediaEqualizerCoreAnimation.canvasSize.width,
            height: MediaEqualizerCoreAnimation.canvasSize.height
        )
    }

    override func layout() {
        super.layout()
        MediaEqualizerCoreAnimation.layout(barLayers, in: bounds)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAnimation()
    }

    private func applyAnimation() {
        MediaEqualizerCoreAnimation.layout(barLayers, in: bounds)
        MediaEqualizerCoreAnimation.apply(to: barLayers, reduceMotion: reduceMotion)
    }
}

struct MediaEqualizerBars: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MediaEqualizerNSView {
        let view = MediaEqualizerNSView(
            frame: NSRect(origin: .zero, size: MediaEqualizerCoreAnimation.canvasSize)
        )
        view.reduceMotion = reduceMotion
        return view
    }

    func updateNSView(_ nsView: MediaEqualizerNSView, context: Context) {
        nsView.reduceMotion = reduceMotion
    }
}
