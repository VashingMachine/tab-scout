import AppKit

/// A tab `sweep` could close: when it was last seen, if Tab Scout knows, and where it is.
struct SweepCandidate {
    let tab: BrowserTab
    let lastSeen: Date?
    let detail: String
}

private extension NSView {
    var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

/// The colors of tabs about to go: amber for those just past the dial's mark, deepening to coral for the oldest.
enum SweepTint {
    static func color(at position: Double, dark: Bool) -> NSColor {
        let share = CGFloat(min(max(position, 0), 1))
        let (young, old): ((CGFloat, CGFloat, CGFloat), (CGFloat, CGFloat, CGFloat)) = dark
            ? ((1.0, 0.74, 0.32), (1.0, 0.36, 0.40))
            : ((0.93, 0.55, 0.08), (0.87, 0.20, 0.27))
        return NSColor(srgbRed: young.0 + (old.0 - young.0) * share, green: young.1 + (old.1 - young.1) * share,
                       blue: young.2 + (old.2 - young.2) * share, alpha: 1)
    }
}

/// One layer of something drawn on the palette's glass, such as the sweep dial. Its gray scale lies on a vibrant
/// layer, so it stays legible over whatever is behind the palette as the system's own labels do; its colors lie
/// above that on a plain layer, as drawn.
final class PaintedPlane: NSView {
    private let vibrant: Bool
    private let paint: () -> Void

    init(vibrant: Bool, paint: @escaping () -> Void) {
        self.vibrant = vibrant
        self.paint = paint
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var allowsVibrancy: Bool { vibrant }
    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) { paint() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The sweep dial: a knob set to how long a tab may go unviewed, down to everything. Around it, the open tabs stand
/// as bars at their age, so turning it shows which light up to go. It clicks through `SweepAge.stops`; a drag around
/// the ring follows the pointer, a drag on the cap or a scroll turns it a stop at a time.
final class SweepDialView: NSView {
    /// The time the dial is set to. Setting it turns the pointer there smoothly.
    var hours = SweepAge.standard {
        didSet {
            guard hours != oldValue else { return }
            target = SweepAge.position(Double(hours))
            animate()
            setAccessibilityValue(SweepAge.describe(hours))
        }
    }
    /// How many tabs would go, for the readout.
    var count = 0 { didSet { if count != oldValue { redraw() } } }
    /// The open tabs' ages, as places on the dial.
    var positions: [Double] = [] {
        didSet {
            var bins = [Int](repeating: 0, count: Self.binCount)
            for position in positions { bins[min(max(Int(position * Double(Self.binCount)), 0), Self.binCount - 1)] += 1 }
            self.bins = bins
            redraw()
        }
    }
    /// The dial was turned to a new time with the mouse or a scroll.
    var onTurn: ((Int) -> Void)?

    private static let binCount = 54
    private static let start = 225.0
    private static let span = 270.0
    private var bins = [Int](repeating: 0, count: binCount)
    private var target = SweepAge.position(Double(SweepAge.standard))
    private var shown = SweepAge.position(Double(SweepAge.standard))
    private var velocity = 0.0
    private var timer: Timer?
    private var lastTick = CACurrentMediaTime()
    private var dragOnCap: (start: CGFloat, hours: Int)?
    private var scrolled: CGFloat = 0
    private var marks: PaintedPlane!
    private var face: PaintedPlane!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        marks = PaintedPlane(vibrant: true) { [unowned self] in drawMarks() }
        face = PaintedPlane(vibrant: false) { [unowned self] in drawFace() }
        for plane in [marks!, face!] {
            plane.frame = bounds
            addSubview(plane)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Close tabs not viewed for")
        setAccessibilityValue(SweepAge.describe(hours))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Puts the pointer at the time at once, as when the dial first shows.
    func settle() {
        shown = target
        velocity = 0
        timer?.invalidate()
        timer = nil
        redraw()
    }

    private func redraw() {
        marks.needsDisplay = true
        face.needsDisplay = true
    }

    // MARK: Geometry

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY - 2) }
    private var outer: CGFloat { min(bounds.width, bounds.height) / 2 }
    private var track: CGFloat { outer - 38 }
    private var barBase: CGFloat { track - 30 }
    private var barLength: CGFloat { 21 }
    private var cap: CGFloat { track - 43 }

    private func angle(_ position: Double) -> CGFloat {
        CGFloat((Self.start - Self.span * position) * .pi / 180)
    }

    private func point(_ position: Double, _ radius: CGFloat) -> CGPoint {
        let theta = angle(position)
        return CGPoint(x: center.x + cos(theta) * radius, y: center.y + sin(theta) * radius)
    }

    /// The place on the dial a point is at; the gap at the bottom goes to the nearer end.
    private func position(at point: CGPoint) -> Double {
        let degrees = atan2(Double(point.y - center.y), Double(point.x - center.x)) * 180 / .pi
        var turned = (Self.start - degrees).truncatingRemainder(dividingBy: 360)
        if turned < 0 { turned += 360 }
        if turned > Self.span { return turned < Self.span + (360 - Self.span) / 2 ? 1 : 0 }
        return turned / Self.span
    }

    // MARK: Drawing

    override var isFlipped: Bool { false }

    /// Where the pointer is drawn. The spring overshoots a little, but never past either end: an arc from beyond the
    /// end back to it would run the long way round, as a whole ring.
    private var drawn: Double { min(max(shown, 0), 1) }

    /// The gray scale: tabs that stay, the empty stretches, the plain ring, the ticks and their names, the needle.
    private func drawMarks() {
        let dark = isDark
        drawBars(going: false, dark: dark)
        drawKeptTrack(dark: dark)
        drawTicks()
        drawNeedle(dark: dark)
    }

    /// The colors of what goes, glowing a little in the dark, and the knob with its handle.
    private func drawFace() {
        let dark = isDark
        // One layer, so the glow is blurred once.
        let context = NSGraphicsContext.current?.cgContext
        if dark, let context {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 7, color: SweepTint.color(at: 1, dark: true).withAlphaComponent(0.55).cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        drawBars(going: true, dark: dark)
        drawSweptTrack(dark: dark)
        if dark, let context {
            context.endTransparencyLayer()
            context.restoreGState()
        }
        drawCap(dark: dark)
        drawReadout(dark: dark)
        drawThumb(dark: dark)
    }

    private func line(_ position: Double, from inner: CGFloat, to outer: CGFloat, width: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.move(to: point(position, inner))
        path.line(to: point(position, outer))
        path.lineWidth = width
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    /// A bar per stretch of the dial, as long as the tabs last seen then are many. Empty stretches keep a faint dot,
    /// so the ring reads as a scale; those are gray wherever they are.
    private func drawBars(going: Bool, dark: Bool) {
        let most = max(bins.max() ?? 0, 1)
        for (index, count) in bins.enumerated() {
            let middle = (Double(index) + 0.5) / Double(Self.binCount)
            if count == 0 {
                guard !going else { continue }
                let dot = point(middle, barBase)
                NSColor.labelColor.withAlphaComponent(0.18).setFill()
                NSBezierPath(ovalIn: NSRect(x: dot.x - 1, y: dot.y - 1, width: 2, height: 2)).fill()
                continue
            }
            guard (middle >= drawn) == going else { continue }
            let length = 3 + (barLength - 3) * CGFloat((Double(count) / Double(most)).squareRoot())
            line(middle, from: barBase, to: barBase + length, width: 3,
                 color: going ? SweepTint.color(at: middle, dark: dark) : NSColor.labelColor.withAlphaComponent(0.3))
        }
    }

    /// The ring past the pointer, warming from amber to coral where tabs go.
    private func drawSweptTrack(dark: Bool) {
        guard drawn < 0.998 else { return }
        let pieces = max(Int((1 - drawn) * 120), 1)
        for piece in 0..<pieces {
            let from = drawn + (1 - drawn) * Double(piece) / Double(pieces)
            let to = drawn + (1 - drawn) * Double(piece + 1) / Double(pieces)
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: track, startAngle: Self.start - Self.span * from,
                          endAngle: Self.start - Self.span * min(to + 0.002, 1), clockwise: true)
            arc.lineWidth = 4
            arc.lineCapStyle = piece == pieces - 1 ? .round : .butt
            SweepTint.color(at: (from + to) / 2, dark: dark).setStroke()
            arc.stroke()
        }
    }

    /// The ring up to the pointer, plain.
    private func drawKeptTrack(dark: Bool) {
        guard drawn > 0.002 else { return }
        let kept = NSBezierPath()
        kept.appendArc(withCenter: center, radius: track, startAngle: Self.start, endAngle: Self.start - Self.span * drawn, clockwise: true)
        kept.lineWidth = 4
        kept.lineCapStyle = .round
        NSColor.labelColor.withAlphaComponent(0.2).setStroke()
        kept.stroke()
    }

    private func drawTicks() {
        for stop in SweepAge.stops {
            let position = SweepAge.position(Double(stop))
            let named = SweepAge.labeled.contains(stop)
            let tick: CGFloat = named ? 14 : 11
            line(position, from: track + 8, to: track + tick, width: named ? 1.5 : 1,
                 color: NSColor.labelColor.withAlphaComponent(named ? 0.45 : 0.22))
            guard named else { continue }
            let near = abs(position - drawn) < 0.01
            let text = NSAttributedString(string: SweepAge.short(stop), attributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: near ? .bold : .medium),
                .foregroundColor: near ? NSColor.labelColor : NSColor.secondaryLabelColor
            ])
            let size = text.size()
            let theta = angle(position)
            let reach = track + 18 + abs(cos(theta)) * size.width / 2 + abs(sin(theta)) * size.height / 2
            let spot = CGPoint(x: center.x + cos(theta) * reach, y: center.y + sin(theta) * reach)
            text.draw(at: NSPoint(x: spot.x - size.width / 2, y: spot.y - size.height / 2))
        }
    }

    private func drawNeedle(dark: Bool) {
        line(drawn, from: cap + 4, to: track - 4, width: 1.5, color: NSColor.labelColor.withAlphaComponent(dark ? 0.5 : 0.4))
    }

    /// The knob itself: a lit cap with a fine grip around its edge that turns with it.
    private func drawCap(dark: Bool) {
        let rect = NSRect(x: center.x - cap, y: center.y - cap, width: cap * 2, height: cap * 2)
        let body = NSBezierPath(ovalIn: rect)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.45 : 0.18)
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowBlurRadius = 10
        shadow.set()
        (dark ? NSColor(white: 0.2, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()
        let gradient = dark
            ? NSGradient(starting: NSColor(white: 0.34, alpha: 1), ending: NSColor(white: 0.16, alpha: 1))
            : NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(white: 0.89, alpha: 1))
        gradient?.draw(in: body, angle: -90)
        let rim = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        rim.lineWidth = 1
        (dark ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.08)).setStroke()
        rim.stroke()
        // The grip turns with the pointer, a quarter turn more than it, so a turn reads as a turn.
        let grip = 48
        for mark in 0..<grip {
            let theta = angle(drawn) * 1.25 + CGFloat(mark) * 2 * .pi / CGFloat(grip)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: center.x + cos(theta) * (cap - 5), y: center.y + sin(theta) * (cap - 5)))
            path.line(to: CGPoint(x: center.x + cos(theta) * (cap - 1.5), y: center.y + sin(theta) * (cap - 1.5)))
            path.lineWidth = 1
            (dark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.07)).setStroke()
            path.stroke()
        }
        let dot = point(drawn, cap - 8)
        SweepTint.color(at: drawn, dark: dark).setFill()
        NSBezierPath(ovalIn: NSRect(x: dot.x - 2.5, y: dot.y - 2.5, width: 5, height: 5)).fill()
    }

    private func drawReadout(dark: Bool) {
        let rounded = { (size: CGFloat, weight: NSFont.Weight) -> NSFont in
            let font = NSFont.systemFont(ofSize: size, weight: weight)
            return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
        }
        let caption = NSAttributedString(string: hours <= SweepAge.everything ? "SWEEP" : "UNSEEN FOR", attributes: [
            .font: NSFont.systemFont(ofSize: 7.5, weight: .semibold), .kern: 0.9, .foregroundColor: NSColor.secondaryLabelColor
        ])
        let value = NSAttributedString(string: SweepAge.describe(hours), attributes: [
            .font: rounded(SweepAge.describe(hours).count > 7 ? 15 : 17, .semibold), .foregroundColor: NSColor.labelColor
        ])
        let tally = NSAttributedString(string: count == 0 ? "no tabs" : PaletteCommand.counted(count, "tab"), attributes: [
            .font: rounded(10.5, .semibold),
            .foregroundColor: count == 0 ? NSColor.secondaryLabelColor : SweepTint.color(at: target, dark: dark)
        ])
        for (text, offset) in [(caption, CGFloat(15)), (value, CGFloat(0)), (tally, CGFloat(-16))] {
            let size = text.size()
            text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y + offset - size.height / 2))
        }
    }

    /// The handle on the ring, where the dial points.
    private func drawThumb(dark: Bool) {
        let spot = point(drawn, track)
        let rect = NSRect(x: spot.x - 6, y: spot.y - 6, width: 12, height: 12)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSGraphicsContext.restoreGraphicsState()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 2.5, dy: 2.5))
        SweepTint.color(at: drawn, dark: dark).setFill()
        ring.fill()
    }

    // MARK: Motion

    /// Springs the pointer to the time set, with a touch of overshoot, as a detent would.
    private func animate() {
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return settle() }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = CACurrentMediaTime()
        var left = min(now - lastTick, 0.05)
        lastTick = now
        let stiffness = 260.0, damping = 2 * stiffness.squareRoot() * 0.82
        while left > 0 {
            let step = min(left, 1.0 / 240)
            velocity += (stiffness * (target - shown) - damping * velocity) * step
            shown += velocity * step
            left -= step
        }
        if abs(target - shown) < 0.0004 && abs(velocity) < 0.004 { settle() } else { redraw() }
    }

    private func turn(to stop: Int) {
        guard stop != hours else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onTurn?(stop)
    }

    // MARK: Mouse and scroll

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return hypot(local.x - center.x, local.y - center.y) <= outer ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let spot = convert(event.locationInWindow, from: nil)
        // On the cap the knob turns like a fader, up for longer; anywhere else it goes where it is pressed.
        if hypot(spot.x - center.x, spot.y - center.y) <= cap {
            dragOnCap = (spot.y, hours)
        } else {
            dragOnCap = nil
            turn(to: SweepAge.stop(at: position(at: spot)))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let spot = convert(event.locationInWindow, from: nil)
        if let drag = dragOnCap {
            turn(to: SweepAge.step(drag.hours, by: Int(((spot.y - drag.start) / 14).rounded(.towardZero))))
        } else {
            turn(to: SweepAge.stop(at: position(at: spot)))
        }
    }

    override func mouseUp(with event: NSEvent) { dragOnCap = nil }

    /// Fingers up or right turn it on, a stop per short stretch; a mouse wheel turns a stop per notch.
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { scrolled = 0 }
        let vertical = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        var delta = vertical ? event.scrollingDeltaY : -event.scrollingDeltaX
        if event.isDirectionInvertedFromDevice { delta = -delta }
        guard event.hasPreciseScrollingDeltas else {
            if delta != 0 { turn(to: SweepAge.step(hours, by: delta > 0 ? 1 : -1)) }
            return
        }
        scrolled += delta
        let steps = Int((scrolled / 16).rounded(.towardZero))
        guard steps != 0 else { return }
        scrolled -= CGFloat(steps) * 16
        turn(to: SweepAge.step(hours, by: steps))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func accessibilityPerformIncrement() -> Bool { turn(to: SweepAge.step(hours, by: 1)); return true }
    override func accessibilityPerformDecrement() -> Bool { turn(to: SweepAge.step(hours, by: -1)); return true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { settle() }
    }
}

/// One tab in the sweep list: whether it goes, its icon, title, where it is and how long ago it was seen.
private final class SweepTabCell: NSTableCellView {
    private let mark = NSImageView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let age = NSTextField(labelWithString: "")
    var url: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("sweepCell")
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        age.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        age.alignment = .right
        mark.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for view in [mark, icon, title, detail, age] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        age.setContentCompressionResistancePriority(.required, for: .horizontal)
        age.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            mark.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            mark.widthAnchor.constraint(equalToConstant: 16),
            icon.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 9),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            title.trailingAnchor.constraint(lessThanOrEqualTo: age.leadingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: age.leadingAnchor, constant: -8),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 0),
            age.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            age.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ candidate: SweepCandidate, kept: Bool, now: Date, image: NSImage?, dark: Bool, position: Double) {
        url = candidate.tab.url
        title.stringValue = candidate.tab.displayTitle
        title.textColor = kept ? .tertiaryLabelColor : .labelColor
        detail.stringValue = candidate.detail
        detail.textColor = kept ? .tertiaryLabelColor : .secondaryLabelColor
        age.stringValue = kept ? "kept" : candidate.lastSeen.map { SweepAge.ago(now.timeIntervalSince($0)) } ?? "–"
        age.textColor = kept ? .tertiaryLabelColor : SweepTint.color(at: position, dark: dark)
        mark.image = NSImage(systemSymbolName: kept ? "circle" : "checkmark.circle.fill", accessibilityDescription: kept ? "Kept" : "Closes")
        mark.contentTintColor = kept ? .tertiaryLabelColor : SweepTint.color(at: position, dark: dark)
        setIcon(image)
        icon.alphaValue = kept ? 0.45 : 1
        let seen = candidate.lastSeen.map { "last seen " + DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) }
            ?? "not seen by Tab Scout yet"
        toolTip = candidate.tab.displayTitle + "\n" + candidate.tab.url + "\n" + seen.prefix(1).uppercased() + seen.dropFirst()
        setAccessibilityLabel("\(candidate.tab.displayTitle), \(kept ? "kept" : "closes"), \(seen)")
    }

    func setIcon(_ image: NSImage?) {
        icon.image = image ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.contentTintColor = image == nil ? .secondaryLabelColor : nil
    }
}

/// A soft rounded highlight for the row the arrow keys are on, the same whether or not the list has focus.
final class SoftRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 1)
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
    }
}

/// A list that takes clicks but leaves the keyboard with the search field, where the palette reads every key.
final class PassiveTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

/// Offers sideways swipes to the palette, which switches places with them, as the results do.
private final class SweepScrollView: NSScrollView {
    var sideways: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if sideways?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

/// The keys a panel answers to, drawn as small keycaps.
final class KeyHintsView: NSView {
    var keys: [(cap: String, label: String)] = [] { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 18) }
    override var allowsVibrancy: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 2
        for key in keys {
            let cap = NSAttributedString(string: key.cap, attributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor
            ])
            let label = NSAttributedString(string: key.label, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: NSColor.secondaryLabelColor
            ])
            let capSize = cap.size()
            let box = NSRect(x: x, y: bounds.midY - 8, width: max(capSize.width + 10, 18), height: 16)
            let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            path.fill()
            path.lineWidth = 1
            NSColor.labelColor.withAlphaComponent(0.22).setStroke()
            path.stroke()
            cap.draw(at: NSPoint(x: box.midX - capSize.width / 2, y: box.midY - capSize.height / 2))
            let labelSize = label.size()
            label.draw(at: NSPoint(x: box.maxX + 5, y: bounds.midY - labelSize.height / 2))
            x = box.maxX + 5 + labelSize.width + 14
        }
    }
}

/// What `sweep` opens over the results: the dial on the left and, beside it, the tabs it would close, oldest first.
/// The arrow keys turn the dial and walk the list, Space keeps a tab, and Enter closes the rest.
final class SweepPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    /// The time or the tabs kept changed.
    var onChange: (() -> Void)?
    var sideways: ((NSEvent) -> Bool)? {
        get { scroll.sideways }
        set { scroll.sideways = newValue }
    }
    var favicon: ((String) -> NSImage?)?
    var requestFavicon: ((String, @escaping (NSImage?) -> Void) -> Void)?

    private(set) var hours = SweepAge.standard
    /// The place whose tabs these are, named in the panel so it is clear what is swept.
    var place = ""
    private var candidates: [SweepCandidate] = []
    private var now = Date()
    private var kept: Set<BrowserTab> = []
    /// The tabs past the dial's time, oldest first, whether kept or not.
    private var listed: [SweepCandidate] = []

    private let dial = SweepDialView()
    private let heading = NSTextField(labelWithString: "")
    private let subheading = NSTextField(labelWithString: "")
    private let table = PassiveTableView()
    private let scroll = SweepScrollView()
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let keys = KeyHintsView()

    /// The tabs Enter closes: those past the time, less the ones kept.
    var doomed: [BrowserTab] {
        Array(listed.filter { !kept.contains($0.tab) }.prefix(TabTidy.limit).map(\.tab))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        dial.onTurn = { [weak self] stop in self?.setHours(stop) }
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        subheading.font = .systemFont(ofSize: 11)
        subheading.textColor = .secondaryLabelColor
        subheading.lineBreakMode = .byTruncatingTail
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tab"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 38
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.setAccessibilityLabel("Tabs sweep closes")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = table
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        for view in [dial, heading, subheading, scroll, empty, keys] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            dial.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            dial.centerYAnchor.constraint(equalTo: centerYAnchor),
            dial.widthAnchor.constraint(equalToConstant: 262),
            dial.heightAnchor.constraint(equalToConstant: 262),
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            heading.leadingAnchor.constraint(equalTo: dial.trailingAnchor, constant: 18),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            subheading.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 1),
            subheading.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            subheading.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: subheading.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: dial.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: keys.topAnchor, constant: -6),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -40),
            keys.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            keys.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Opens on `hours` with nothing kept yet.
    func show(hours: Int, candidates: [SweepCandidate], now: Date) {
        kept = []
        self.hours = hours
        dial.hours = hours
        dial.settle()
        update(candidates: candidates, now: now)
        select(0)
    }

    /// Takes in a fresh list of tabs, as after a place switch or a tab closing elsewhere; kept tabs stay kept.
    func update(candidates: [SweepCandidate], now: Date) {
        let selected = listed.indices.contains(table.selectedRow) ? listed[table.selectedRow].tab : nil
        self.candidates = candidates
        self.now = now
        kept.formIntersection(candidates.map(\.tab))
        dial.positions = candidates.map { $0.lastSeen.map { SweepAge.position(now.timeIntervalSince($0) / 3600) } ?? 0 }
        refresh()
        if let selected { select(listed.firstIndex { $0.tab == selected } ?? min(table.selectedRow, listed.count - 1)) }
    }

    func turn(by steps: Int) { setHours(SweepAge.step(hours, by: steps)) }

    /// Puts the dial's pointer where it is going at once, for a still picture.
    func settle() { dial.settle() }

    func moveSelection(by step: Int) {
        guard !listed.isEmpty else { return }
        select(min(max(table.selectedRow + step, 0), listed.count - 1))
    }

    /// Keeps the selected tab open, or lets it go again.
    func toggleSelected() { toggle(table.selectedRow) }

    private func setHours(_ new: Int) {
        guard new != hours else { return }
        let selected = listed.indices.contains(table.selectedRow) ? listed[table.selectedRow].tab : nil
        hours = new
        dial.hours = new
        refresh()
        select(selected.flatMap { tab in listed.firstIndex { $0.tab == tab } } ?? 0)
        onChange?()
    }

    private func toggle(_ row: Int) {
        guard listed.indices.contains(row) else { return }
        let tab = listed[row].tab
        if kept.remove(tab) == nil { kept.insert(tab) }
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        select(row)
        describe()
        onChange?()
    }

    private func select(_ row: Int) {
        guard listed.indices.contains(row) else { return table.deselectAll(nil) }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func clicked(_ sender: Any?) {
        toggle(table.clickedRow)
    }

    /// Lists the tabs past the time, oldest first. Everything takes tabs without a record too, last.
    private func refresh() {
        let cutoff = now.addingTimeInterval(-Double(hours) * 3600)
        listed = candidates.filter { candidate in
            hours <= SweepAge.everything || (candidate.lastSeen.map { $0 < cutoff } ?? false)
        }.sorted { ($0.lastSeen ?? .distantFuture) < ($1.lastSeen ?? .distantFuture) }
        table.reloadData()
        describe()
    }

    private func describe() {
        let going = doomed.count
        let span = SweepAge.describe(hours)
        let dark = isDark
        let tint = SweepTint.color(at: SweepAge.position(Double(hours)), dark: dark)
        dial.count = going
        let title = NSMutableAttributedString()
        if going == 0 {
            title.append(NSAttributedString(string: listed.isEmpty ? "Nothing to sweep" : "Every tab kept"))
        } else {
            title.append(NSAttributedString(string: "\(going)", attributes: [.foregroundColor: tint]))
            title.append(NSAttributedString(string: going == 1 ? " tab to close" : " tabs to close"))
        }
        heading.attributedStringValue = title
        let keptCount = listed.count - listed.filter { !kept.contains($0.tab) }.count
        let which = hours <= SweepAge.everything ? "every tab but the one on screen" : "not seen for \(span) or longer"
        subheading.stringValue = (place.isEmpty ? which.prefix(1).uppercased() + which.dropFirst() : "\(place) · \(which)")
            + (keptCount > 0 ? " · \(keptCount) kept" : "")
        empty.isHidden = !listed.isEmpty
        if candidates.isEmpty {
            empty.stringValue = "No other tab here"
        } else if candidates.allSatisfy({ $0.lastSeen == nil }) {
            empty.stringValue = "Tab Scout has not seen these tabs yet.\nTurn the dial to all to sweep them anyway."
        } else {
            empty.stringValue = "No tab here went unseen for \(span).\nTurn the dial left to reach fresher ones."
        }
        keys.keys = going > 0
            ? [("return", "close \(going)"), ("← →", "turn"), ("space", "keep"), ("esc", "back")]
            : [("← →", "turn"), ("esc", "back")]
        setAccessibilityLabel("Sweep: \(going) of \(listed.count) tabs\(SweepAge.reason(hours)) close")
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { listed.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SoftRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard listed.indices.contains(row) else { return nil }
        let candidate = listed[row]
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("sweepCell"), owner: self) as? SweepTabCell ?? SweepTabCell()
        let position = candidate.lastSeen.map { SweepAge.position(now.timeIntervalSince($0) / 3600) } ?? 0
        let url = candidate.tab.url
        cell.configure(candidate, kept: kept.contains(candidate.tab), now: now, image: favicon?(url), dark: isDark, position: position)
        if favicon?(url) == nil {
            requestFavicon?(url) { [weak cell] image in
                guard let cell, cell.url == url, let image else { return }
                cell.setIcon(image)
            }
        }
        return cell
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !listed.isEmpty { table.reloadData() }
        describe()
    }
}
