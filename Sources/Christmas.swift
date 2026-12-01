import AppKit
import SwiftUI

/// The same throws every time, so the snow and the lights sit where they sat before.
private struct Dice {
    private var seed: UInt32

    init(_ seed: UInt32) { self.seed = seed }

    mutating func roll() -> CGFloat {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        return CGFloat(seed) / CGFloat(UInt32.max)
    }

    mutating func roll(_ range: ClosedRange<CGFloat>) -> CGFloat {
        range.lowerBound + roll() * (range.upperBound - range.lowerBound)
    }
}

/// The pictures of the Christmas theme, all drawn here rather than shipped as files.
enum ChristmasArt {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    /// The colors of the lights, in the order they hang. Gold comes first, so no red bulb hangs right over the hat.
    static let bulbs = [ProfileColor(hex: 0xFFC233), ProfileColor(hex: 0x35D07F), ProfileColor(hex: 0x4AA5FF), ProfileColor(hex: 0xFF5148)]

    /// Snow is white on the dark palette. On the light one white would not show, so it takes the blue of its shadows.
    static func snow(dark: Bool) -> NSColor {
        dark ? .white : NSColor(srgbRed: 0.45, green: 0.64, blue: 0.88, alpha: 1)
    }

    private static func fade(_ color: NSColor, _ alphas: [CGFloat], _ stops: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: space, colors: alphas.map { color.withAlphaComponent($0).cgColor } as CFArray, locations: stops)
    }

    /// A flake far enough away to be a soft dot.
    static func dot(diameter: CGFloat, color: NSColor, scale: CGFloat) -> CGImage? {
        ProfileArt.render(CGSize(width: diameter, height: diameter), scale: scale) { context in
            let center = CGPoint(x: diameter / 2, y: diameter / 2)
            if let gradient = fade(color, [1, 0.92, 0], [0, 0.5, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: diameter / 2, options: [])
            }
        }
    }

    /// A flake close enough to show its six arms, each with a pair of branches.
    static func crystal(diameter: CGFloat, color: NSColor, scale: CGFloat) -> CGImage? {
        ProfileArt.render(CGSize(width: diameter, height: diameter), scale: scale) { context in
            let reach = diameter / 2 - 0.6
            context.translateBy(x: diameter / 2, y: diameter / 2)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(max(diameter / 13, 0.8))
            context.setLineCap(.round)
            for _ in 0..<6 {
                context.move(to: .zero)
                context.addLine(to: CGPoint(x: 0, y: reach))
                for side in [-1.0, 1.0] as [CGFloat] {
                    context.move(to: CGPoint(x: 0, y: reach * 0.52))
                    context.addLine(to: CGPoint(x: side * reach * 0.3, y: reach * 0.82))
                }
                context.rotate(by: .pi / 3)
            }
            context.strokePath()
        }
    }

    /// The light a bulb throws around itself.
    static func glow(_ color: ProfileColor, diameter: CGFloat, dark: Bool, scale: CGFloat) -> CGImage? {
        ProfileArt.render(CGSize(width: diameter, height: diameter), scale: scale) { context in
            let center = CGPoint(x: diameter / 2, y: diameter / 2)
            let light = color.lit(saturation: dark ? 0.9 : 1, brightness: 1.2)
            if let gradient = fade(light, dark ? [0.62, 0.2, 0] : [0.5, 0.16, 0], [0, 0.45, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: diameter / 2, options: [])
            }
        }
    }

    /// Where a string of lights hangs across `width`: pinned to the top edge at even steps, sagging between the
    /// pins, with bulbs spaced along each sag. The top edge is at `top`.
    static func lights(width: CGFloat, top: CGFloat) -> (wire: CGPath, bulbs: [CGPoint]) {
        let inset: CGFloat = 20
        let sag: CGFloat = 4.5
        let swags = max(Int(((width - inset * 2) / 86).rounded()), 1)
        let span = (width - inset * 2) / CGFloat(swags)
        // The wire comes over the edge from above, so it reads as tucked behind the palette.
        let pinned = top + 1.5
        let wire = CGMutablePath()
        var bulbs: [CGPoint] = []
        for swag in 0..<swags {
            let start = CGPoint(x: inset + CGFloat(swag) * span, y: pinned)
            let end = CGPoint(x: start.x + span, y: pinned)
            let control = CGPoint(x: start.x + span / 2, y: 2 * (top - sag) - pinned)
            wire.move(to: start)
            wire.addQuadCurve(to: end, control: control)
            for share in [0.14, 0.38, 0.62, 0.86] as [CGFloat] {
                let rest = 1 - share
                bulbs.append(CGPoint(x: rest * rest * start.x + 2 * share * rest * control.x + share * share * end.x,
                                     y: rest * rest * start.y + 2 * share * rest * control.y + share * share * end.y))
            }
        }
        return (wire, bulbs)
    }

    static let bulbSize = CGSize(width: 4.6, height: 6)
    static let socketHeight: CGFloat = 1.8

    /// The wire and its bulbs, each hanging from the point of the wire it is fixed to.
    static func string(size: CGSize, dark: Bool, scale: CGFloat) -> CGImage? {
        ProfileArt.render(size, scale: scale) { context in
            let hung = lights(width: size.width, top: size.height)
            let cord = dark ? NSColor(srgbRed: 0.36, green: 0.62, blue: 0.45, alpha: 0.95) : NSColor(srgbRed: 0.16, green: 0.42, blue: 0.27, alpha: 0.9)
            context.addPath(hung.wire)
            context.setStrokeColor(cord.cgColor)
            context.setLineWidth(1)
            context.setLineCap(.round)
            context.strokePath()
            for (index, point) in hung.bulbs.enumerated() {
                let color = bulbs[index % bulbs.count]
                let socket = CGRect(x: point.x - 1.3, y: point.y - socketHeight - 0.2, width: 2.6, height: socketHeight)
                context.setFillColor(cord.withAlphaComponent(1).cgColor)
                context.addPath(CGPath(roundedRect: socket, cornerWidth: 0.6, cornerHeight: 0.6, transform: nil))
                context.fillPath()
                let glass = CGRect(x: point.x - bulbSize.width / 2, y: socket.minY - bulbSize.height + 0.6, width: bulbSize.width, height: bulbSize.height)
                context.saveGState()
                context.addEllipse(in: glass)
                context.clip()
                let shades = [color.lit(saturation: 0.7, brightness: 1.3), color.lit(saturation: 1, brightness: dark ? 1 : 0.94)]
                if let gradient = CGGradient(colorsSpace: space, colors: shades.map(\.cgColor) as CFArray, locations: [0, 1]) {
                    let lit = CGPoint(x: glass.midX - 0.6, y: glass.midY + 1)
                    context.drawRadialGradient(gradient, startCenter: lit, startRadius: 0, endCenter: lit, endRadius: bulbSize.height * 0.7,
                                               options: [.drawsAfterEndLocation])
                }
                context.restoreGState()
                context.setFillColor(NSColor.white.withAlphaComponent(0.7).cgColor)
                context.fillEllipse(in: CGRect(x: glass.minX + 0.9, y: glass.maxY - 2.6, width: 1.3, height: 1.7))
            }
        }
    }

    static let hatSize = CGSize(width: 26, height: 22)

    /// A Santa hat tipped to the left, its tip flopped over to the right with a pompom on the end.
    static func hat(dark: Bool, scale: CGFloat) -> CGImage? {
        ProfileArt.render(hatSize, scale: scale) { context in
            // Drawn upright around the middle of the brim's lower edge, then tipped.
            context.translateBy(x: 11.5, y: 4.5)
            context.rotate(by: 0.3)
            // Up the left side to the peak, over and down to the tip, back under the tip, and down the right side.
            let cone = CGMutablePath()
            cone.move(to: CGPoint(x: -5.6, y: 2.6))
            cone.addCurve(to: CGPoint(x: 0.4, y: 13.4), control1: CGPoint(x: -5.4, y: 8.6), control2: CGPoint(x: -3.4, y: 13))
            cone.addCurve(to: CGPoint(x: 9.3, y: 6.6), control1: CGPoint(x: 4.8, y: 13.9), control2: CGPoint(x: 8.8, y: 11.4))
            cone.addCurve(to: CGPoint(x: 5.5, y: 8.6), control1: CGPoint(x: 8.2, y: 8.2), control2: CGPoint(x: 6.8, y: 9.2))
            cone.addCurve(to: CGPoint(x: 5.6, y: 2.6), control1: CGPoint(x: 5.9, y: 6.8), control2: CGPoint(x: 5.8, y: 4.6))
            cone.closeSubpath()
            let brim = CGPath(roundedRect: CGRect(x: -7, y: -0.4, width: 14, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil)
            let pompom = CGRect(x: 7.1, y: 3.3, width: 4.6, height: 4.6)
            // One soft shadow under the whole hat, so its white fur stands off the light palette too.
            context.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 1.6, color: NSColor.black.withAlphaComponent(dark ? 0.45 : 0.28).cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.saveGState()
            context.addPath(cone)
            context.clip()
            let reds = [NSColor(srgbRed: 1, green: 0.38, blue: 0.33, alpha: 1), NSColor(srgbRed: 0.84, green: 0.13, blue: 0.14, alpha: 1)]
            if let gradient = CGGradient(colorsSpace: space, colors: reds.map(\.cgColor) as CFArray, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: -4, y: 12), end: CGPoint(x: 6, y: 2), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.restoreGState()
            context.setFillColor(NSColor.white.cgColor)
            context.addPath(brim)
            context.fillPath()
            context.fillEllipse(in: pompom)
            context.endTransparencyLayer()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            // The fur is a little gray underneath.
            context.setFillColor(NSColor(srgbRed: 0.62, green: 0.7, blue: 0.82, alpha: 0.5).cgColor)
            context.saveGState()
            context.addPath(brim)
            context.clip()
            context.fill(CGRect(x: -7, y: -0.4, width: 14, height: 1.1))
            context.restoreGState()
        }
    }

    /// Snow lying along a ledge `size.width` wide: an uneven line of small drifts thinning out toward both ends.
    static func drift(size: CGSize, dark: Bool, scale: CGFloat) -> CGImage? {
        ProfileArt.render(size, scale: scale) { context in
            let top = CGMutablePath()
            top.move(to: .zero)
            var x: CGFloat = 0
            while x <= size.width {
                let ends = min(x, size.width - x, 26) / 26
                let height = 1.9 + 1.1 * sin(x / 21 + 1) + 0.7 * sin(x / 8.7 + 2.3) + 0.6 * sin(x / 47)
                top.addLine(to: CGPoint(x: x, y: min(max(height, 0.5) * ends, size.height - 0.5)))
                x += 1.5
            }
            top.addLine(to: CGPoint(x: size.width, y: 0))
            top.closeSubpath()
            // On the light palette the snow is told from the glass by the blue shade around it.
            if !dark { context.setShadow(offset: .zero, blur: 1.8, color: snow(dark: false).withAlphaComponent(0.7).cgColor) }
            context.addPath(top)
            context.setFillColor((dark ? NSColor.white.withAlphaComponent(0.86) : NSColor.white).cgColor)
            context.fillPath()
        }
    }
}

/// A piece of the Christmas theme: layers that take no clicks, built again whenever the view's size, the appearance
/// or the screen's sharpness changes. Hidden, it holds no layers, so nothing animates out of sight.
class ChristmasOrnament: NSView {
    private struct Built: Equatable {
        let size: CGSize
        let dark: Bool
        let scale: CGFloat
        let still: Bool
    }

    private var built: Built?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged(_:)),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var isHidden: Bool { didSet { refresh() } }

    override func layout() {
        super.layout()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    /// Reduce Motion turned on stops the snow and the twinkling at once, and turned off starts them again.
    @objc private func displayOptionsChanged(_ note: Notification) { refresh() }

    private func refresh() {
        guard let layer else { return }
        let wanted = isHidden || window == nil || bounds.isEmpty ? nil
            : Built(size: bounds.size, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                    scale: window?.backingScaleFactor ?? 2, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        guard wanted != built else { return }
        built = wanted
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        if let wanted { build(in: layer, size: wanted.size, dark: wanted.dark, scale: wanted.scale, still: wanted.still) }
        CATransaction.commit()
    }

    /// Adds the ornament's layers. With `still`, as Reduce Motion asks, nothing moves or twinkles.
    func build(in layer: CALayer, size: CGSize, dark: Bool, scale: CGFloat, still: Bool) {}

    fileprivate static func forever(_ animation: CAAnimation, lasting duration: CFTimeInterval, from phase: CGFloat) -> CAAnimation {
        animation.duration = duration
        animation.repeatCount = .infinity
        // Each starts partway through its round, so no two keep step.
        animation.timeOffset = duration * CFTimeInterval(phase)
        animation.isRemovedOnCompletion = false
        return animation
    }
}

/// Snow falling slowly behind whatever is in front of it. Near flakes are larger, brighter and faster and show
/// their arms; far ones are faint dots. Each fades in at the top and thins out on the way down, so the snow is
/// lightest where there is most to read.
final class SnowfallView: ChristmasOrnament {
    override func build(in layer: CALayer, size: CGSize, dark: Bool, scale: CGFloat, still: Bool) {
        let color = ChristmasArt.snow(dark: dark)
        let dot = ChristmasArt.dot(diameter: 6, color: color, scale: scale)
        let crystal = ChristmasArt.crystal(diameter: 13, color: color, scale: scale)
        let count = min(max(Int(size.width * size.height / 8500), 12), 70)
        let fall = size.height + 24
        var dice = Dice(0x51F1_5EED)
        for index in 0..<count {
            let near = index % 5 == 4
            let diameter = near ? dice.roll(8.5...12.5) : dice.roll(2.4...5.2)
            let depth = near ? 1 : (diameter - 2.4) / 2.8
            let peak = Float((near ? 0.85 : 0.5 + 0.4 * depth) * (dark ? 1 : 0.9))
            let phase = dice.roll()
            let flake = CALayer()
            flake.contents = near ? crystal : dot
            flake.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            flake.position = CGPoint(x: dice.roll(0...size.width), y: size.height + 12 - phase * fall)
            // Fading in over the first steps, full for a while, then thinning out to nothing at the bottom.
            let fades: [(at: CGFloat, share: Float)] = [(0, 0), (0.07, 1), (0.34, 1), (0.8, 0.3), (1, 0)]
            let after = fades.firstIndex { $0.at >= phase } ?? fades.count - 1
            let before = max(after - 1, 0)
            let between = after == before ? 0 : Float((phase - fades[before].at) / (fades[after].at - fades[before].at))
            flake.opacity = peak * (fades[before].share + (fades[after].share - fades[before].share) * between)
            if near { flake.setAffineTransform(CGAffineTransform(rotationAngle: dice.roll(0...1))) }
            layer.addSublayer(flake)
            let seconds = CFTimeInterval(fall / (near ? dice.roll(30...38) : 15 + 14 * depth + dice.roll(0...5)))
            let sway = (reach: dice.roll(5...14), seconds: CFTimeInterval(dice.roll(2.6...4.8)), phase: dice.roll())
            let turn = (seconds: CFTimeInterval(dice.roll(14...26)), phase: dice.roll())
            guard !still else { continue }
            let down = CABasicAnimation(keyPath: "position.y")
            down.fromValue = size.height + 12
            down.toValue = -12
            flake.add(Self.forever(down, lasting: seconds, from: phase), forKey: "fall")
            let thinning = CAKeyframeAnimation(keyPath: "opacity")
            thinning.values = fades.map { peak * $0.share }
            thinning.keyTimes = fades.map { NSNumber(value: Double($0.at)) }
            flake.add(Self.forever(thinning, lasting: seconds, from: phase), forKey: "thin")
            let drift = CABasicAnimation(keyPath: "transform.translation.x")
            drift.fromValue = -sway.reach
            drift.toValue = sway.reach
            drift.autoreverses = true
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            flake.add(Self.forever(drift, lasting: sway.seconds, from: sway.phase), forKey: "sway")
            if near {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.byValue = (index % 2 == 0 ? 2 : -2) * Double.pi
                flake.add(Self.forever(spin, lasting: turn.seconds, from: turn.phase), forKey: "spin")
            }
        }
    }
}

/// A string of colored lights hung in swags along the top edge, each bulb's glow slowly brightening and dimming
/// in its own time.
final class FairyLightsView: ChristmasOrnament {
    static let height: CGFloat = 24

    override func build(in layer: CALayer, size: CGSize, dark: Bool, scale: CGFloat, still: Bool) {
        let string = CALayer()
        string.frame = CGRect(origin: .zero, size: size)
        string.contents = ChristmasArt.string(size: size, dark: dark, scale: scale)
        let glows = ChristmasArt.bulbs.map { ChristmasArt.glow($0, diameter: 22, dark: dark, scale: scale) }
        var dice = Dice(0x0B1B_5EED)
        for (index, point) in ChristmasArt.lights(width: size.width, top: size.height).bulbs.enumerated() {
            let glow = CALayer()
            glow.contents = glows[index % glows.count]
            glow.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
            glow.position = CGPoint(x: point.x, y: point.y - ChristmasArt.socketHeight - ChristmasArt.bulbSize.height / 2)
            layer.addSublayer(glow)
            let seconds = CFTimeInterval(dice.roll(1.5...3.2))
            let phase = dice.roll()
            guard !still else { continue }
            let twinkle = CABasicAnimation(keyPath: "opacity")
            twinkle.fromValue = 1
            twinkle.toValue = 0.3
            twinkle.autoreverses = true
            twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(Self.forever(twinkle, lasting: seconds, from: phase), forKey: "twinkle")
        }
        // The bulbs sit over their own glows.
        layer.addSublayer(string)
    }
}

/// A Santa hat for the magnifier to wear.
final class SantaHatView: ChristmasOrnament {
    override var intrinsicContentSize: NSSize { ChristmasArt.hatSize }

    override func build(in layer: CALayer, size: CGSize, dark: Bool, scale: CGFloat, still: Bool) {
        let hat = CALayer()
        hat.frame = CGRect(origin: .zero, size: ChristmasArt.hatSize)
        hat.contents = ChristmasArt.hat(dark: dark, scale: scale)
        layer.addSublayer(hat)
    }
}

/// Snow settled on the line under the search field.
final class SnowDriftView: ChristmasOrnament {
    static let height: CGFloat = 6

    override func build(in layer: CALayer, size: CGSize, dark: Bool, scale: CGFloat, still: Bool) {
        let drift = CALayer()
        drift.frame = CGRect(origin: .zero, size: size)
        drift.contents = ChristmasArt.drift(size: size, dark: dark, scale: scale)
        layer.addSublayer(drift)
    }
}

/// Falling snow for a SwiftUI page, such as behind the cards of Settings.
struct Snowfall: NSViewRepresentable {
    func makeNSView(context: Context) -> SnowfallView { SnowfallView() }
    func updateNSView(_ view: SnowfallView, context: Context) {}
}
