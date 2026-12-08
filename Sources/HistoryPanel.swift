import AppKit

private extension NSView {
    var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

/// The color of days with pages on the history calendar, stronger the more pages a day has.
enum HistoryTint {
    static func color(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.42, green: 0.80, blue: 1.0, alpha: 1) : NSColor(srgbRed: 0.0, green: 0.46, blue: 0.90, alpha: 1)
    }

    /// A day's square at a level from `HistoryHeat`.
    static func cell(level: Int, dark: Bool) -> NSColor {
        color(dark: dark).withAlphaComponent([0, 0.26, 0.46, 0.7, 1][min(max(level, 0), 4)])
    }
}

/// Each browser's own icon, to say where a page was visited.
enum BrowserIcon {
    private static var icons: [HistoryProfile.Kind: NSImage] = [:]

    static func image(_ kind: HistoryProfile.Kind) -> NSImage? {
        if let cached = icons[kind] { return cached }
        guard let browser = Browser(rawValue: kind.rawValue),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icons[kind] = icon
        return icon
    }

    static func name(_ kind: HistoryProfile.Kind) -> String {
        Browser(rawValue: kind.rawValue)?.name ?? kind.rawValue.capitalized
    }
}

/// The last half year as a calendar of small squares, a week to a row, this week on top, so it reads downward
/// into the past as the list beside it does. A day's square is stronger the more of the listed pages were visited
/// then; while searching, those are the pages found, so the days a page was visited on light up. A ring marks the
/// day the list is at and glides from day to day as the list moves, a bar beside the weeks shows which ones the
/// list has in view, and a click or a drag goes to a day.
final class HistoryCalendarView: NSView {
    static let weeks = 27
    private static let cell: CGFloat = 9
    private static let pitch: CGFloat = 11
    private static let gutter: CGFloat = 30
    private static let header: CGFloat = 15

    /// How many pages are listed on each day, by the day's start.
    var counts: [Date: Int] = [:] {
        didSet {
            steps = HistoryHeat.steps(Array(counts.values))
            redraw()
        }
    }
    /// The day the list is at: the selected page's, or while the list is scrolled, the one whose heading is on top.
    var selected: Date? { didSet { if selected != oldValue { moveRing() } } }
    /// The earliest and latest day the list has in view.
    var inView: ClosedRange<Date>? { didSet { if inView != oldValue { redraw() } } }
    /// A day with pages was clicked.
    var onPick: ((Date) -> Void)?

    private var now = Date()
    private var calendar = Calendar.current
    /// The days drawn, a week to a row, this week first.
    private var days: [[Date]] = []
    private var today = Date()
    private var steps: [Int] = []
    private var marks: PaintedPlane!
    private var face: PaintedPlane!
    /// The ring alone, so that moving it draws nothing else again.
    private var ring: PaintedPlane!
    /// Where the ring is drawn now, on its way from one day to the next.
    private var ringShown: NSRect?
    private var glide: (from: NSRect, to: NSRect, began: CFTimeInterval)?
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        marks = PaintedPlane(vibrant: true) { [unowned self] in drawMarks() }
        face = PaintedPlane(vibrant: false) { [unowned self] in drawFace() }
        ring = PaintedPlane(vibrant: false) { [unowned self] in drawRing() }
        for plane in [marks!, face!, ring!] {
            plane.frame = bounds
            addSubview(plane)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Days with history")
        set(now: now, calendar: calendar)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.gutter + Self.pitch * 7 - (Self.pitch - Self.cell),
               height: Self.header + Self.pitch * CGFloat(Self.weeks) - (Self.pitch - Self.cell))
    }

    func set(now: Date, calendar: Calendar) {
        self.now = now
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        days = (0..<Self.weeks).map { back in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 7 * back, to: week) }
        }
        redraw()
        settle()
        needsLayout = true
    }

    private func redraw() {
        marks.needsDisplay = true
        face.needsDisplay = true
    }

    // MARK: Ring

    private func ringRect(_ day: Date) -> NSRect? {
        guard let week = week(of: day), let column = days[week].firstIndex(of: day) else { return nil }
        return rect(week: week, weekday: column).insetBy(dx: -2, dy: -2)
    }

    /// Glides the ring to the day it now marks, quickly enough to keep up with a scroll. It appears where it belongs
    /// at once when there was none, and with Reduce Motion on.
    private func moveRing() {
        guard let target = selected.flatMap(ringRect), let from = ringShown, from != target, window != nil,
              !isHiddenOrHasHiddenAncestor, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return settle() }
        glide = (from, target, CACurrentMediaTime())
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            self.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let glide else { return settle() }
        let progress = min((CACurrentMediaTime() - glide.began) / 0.14, 1)
        guard progress < 1 else { return settle() }
        let eased = CGFloat(1 - pow(1 - progress, 3))
        ringShown = NSRect(x: glide.from.minX + (glide.to.minX - glide.from.minX) * eased, y: glide.from.minY + (glide.to.minY - glide.from.minY) * eased,
                           width: glide.to.width, height: glide.to.height)
        ring.needsDisplay = true
    }

    /// Puts the ring on its day at once, as for a still picture.
    func settle() {
        timer?.invalidate()
        timer = nil
        glide = nil
        ringShown = selected.flatMap(ringRect)
        ring.needsDisplay = true
    }

    private func drawRing() {
        guard let ringShown else { return }
        let path = NSBezierPath(roundedRect: ringShown, xRadius: 4, yRadius: 4)
        path.lineWidth = 1.5
        NSColor.labelColor.setStroke()
        path.stroke()
    }

    // MARK: Geometry

    private func rect(week: Int, weekday: Int) -> NSRect {
        NSRect(x: Self.gutter + CGFloat(weekday) * Self.pitch,
               y: bounds.height - Self.header - CGFloat(week) * Self.pitch - Self.cell, width: Self.cell, height: Self.cell)
    }

    private func day(at point: NSPoint) -> Date? {
        let column = Int(((point.x - Self.gutter + 1) / Self.pitch).rounded(.down))
        let week = Int(((bounds.height - Self.header - point.y + 1) / Self.pitch).rounded(.down))
        guard days.indices.contains(week), days[week].indices.contains(column), point.x >= Self.gutter - 1 else { return nil }
        return days[week][column]
    }

    private func week(of date: Date) -> Int? {
        days.firstIndex { week in week.first.map { $0 <= date } ?? false }
    }

    // MARK: Drawing

    /// The gray scale: the weekdays, the months, days without pages and the bar beside the weeks in view.
    private func drawMarks() {
        var symbols = calendar.veryShortStandaloneWeekdaySymbols
        if !symbols.isEmpty { symbols = Array(symbols[(calendar.firstWeekday - 1)...] + symbols[..<(calendar.firstWeekday - 1)]) }
        for (column, symbol) in symbols.prefix(7).enumerated() {
            let text = NSAttributedString(string: symbol, attributes: [
                .font: NSFont.systemFont(ofSize: 8, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor
            ])
            let size = text.size()
            let cell = rect(week: 0, weekday: column)
            text.draw(at: NSPoint(x: cell.midX - size.width / 2, y: bounds.height - size.height - 1))
        }
        var month = 0
        for (week, row) in days.enumerated() {
            // A month is named on the row its latest days are in, where it begins going down.
            if let latest = row.last(where: { $0 <= today }) {
                let its = calendar.component(.month, from: latest)
                if its != month {
                    month = its
                    let text = NSAttributedString(string: HistoryDayName.format(latest, "MMM", calendar: calendar, locale: calendar.locale ?? .current), attributes: [
                        .font: NSFont.systemFont(ofSize: 9.5, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor
                    ])
                    let size = text.size()
                    let cell = rect(week: week, weekday: 0)
                    text.draw(at: NSPoint(x: Self.gutter - 8 - size.width, y: cell.midY - size.height / 2))
                }
            }
            for (column, day) in row.enumerated() where day <= today && (counts[day] ?? 0) == 0 {
                NSColor.labelColor.withAlphaComponent(0.09).setFill()
                NSBezierPath(roundedRect: rect(week: week, weekday: column), xRadius: 2.5, yRadius: 2.5).fill()
            }
        }
        if let inView, let first = week(of: inView.upperBound), let last = week(of: inView.lowerBound) {
            let top = rect(week: first, weekday: 0), bottom = rect(week: last, weekday: 0)
            let bar = NSRect(x: Self.gutter - 5, y: bottom.minY, width: 2, height: top.maxY - bottom.minY)
            NSColor.labelColor.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
    }

    /// The colors: days with pages.
    private func drawFace() {
        let dark = isDark
        for (week, row) in days.enumerated() {
            for (column, day) in row.enumerated() where day <= today {
                guard let count = counts[day], count > 0 else { continue }
                HistoryTint.cell(level: HistoryHeat.level(count, steps: steps), dark: dark).setFill()
                NSBezierPath(roundedRect: rect(week: week, weekday: column), xRadius: 2.5, yRadius: 2.5).fill()
            }
        }
    }

    // MARK: Mouse

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func pick(_ event: NSEvent) {
        guard let day = day(at: convert(event.locationInWindow, from: nil)), (counts[day] ?? 0) > 0 else { return }
        onPick?(day)
    }

    override func mouseDown(with event: NSEvent) { pick(event) }
    override func mouseDragged(with event: NSEvent) { pick(event) }

    override func layout() {
        super.layout()
        settle()
        removeAllToolTips()
        for (week, row) in days.enumerated() {
            for (column, day) in row.enumerated() where day <= today {
                addToolTip(rect(week: week, weekday: column).insetBy(dx: -1, dy: -1), owner: self,
                           userData: UnsafeMutableRawPointer(bitPattern: week * 7 + column + 1))
            }
        }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        let index = Int(bitPattern: userData) - 1
        guard days.indices.contains(index / 7), days[index / 7].indices.contains(index % 7) else { return "" }
        let day = days[index / 7][index % 7]
        let count = counts[day] ?? 0
        return HistoryDayName.title(day, now: now, calendar: calendar) + (HistoryDayName.subtitle(day, now: now, calendar: calendar).map { ", " + $0 } ?? "")
            + "\n" + (count == 0 ? "No pages listed" : PaletteCommand.counted(count, "page"))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
        ring.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { settle() }
    }
}

/// One choice of whose history is listed: every browser's, one browser's with that browser's icon, or one of its
/// profiles'.
private final class HistoryChip: NSView {
    let kind: HistoryProfile.Kind?
    /// The profile the chip stands for, by its id; nil for a chip of a browser or of them all.
    let profile: String?
    var chosen = false {
        didSet {
            label.textColor = chosen ? .labelColor : .secondaryLabelColor
            icon.alphaValue = chosen ? 1 : 0.6
            needsDisplay = true
        }
    }
    var onPress: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    /// A browser's chip, or with nil the one of every browser.
    convenience init(kind: HistoryProfile.Kind?) {
        self.init(title: kind.map(BrowserIcon.name) ?? "All", image: kind.flatMap(BrowserIcon.image), kind: kind, profile: nil,
                  describing: kind.map { BrowserIcon.name($0) + " history" } ?? "Every browser's history")
    }

    /// The chip of one of a browser's profiles, or of one of Zen's spaces, named without the browser, which the chip
    /// above it names.
    convenience init(profile: HistoryTimeline.Profile, front: Bool) {
        self.init(title: profile.label, image: nil, kind: profile.kind, profile: profile.id, describing: profile.name + " history")
        let space = profile.within != nil
        toolTip = (front ? profile.name + (space ? ", the space in front" : ", the profile in front") : profile.name)
            + (space ? "\nThe pages visited in this space's container" : "")
        // A row of many profiles names them shorter and never widens the palette: both holds are weaker than the
        // window's on its own size.
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let least = widthAnchor.constraint(greaterThanOrEqualToConstant: 40)
        least.priority = NSLayoutConstraint.Priority(400)
        least.isActive = true
    }

    private init(title: String, image: NSImage?, kind: HistoryProfile.Kind?, profile: String?, describing: String) {
        self.kind = kind
        self.profile = profile
        super.init(frame: .zero)
        label.stringValue = title
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        icon.image = image
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.alphaValue = 0.6
        icon.isHidden = icon.image == nil
        for view in [icon, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 13),
            icon.heightAnchor.constraint(equalToConstant: 13),
            label.leadingAnchor.constraint(equalTo: icon.isHidden ? leadingAnchor : icon.trailingAnchor, constant: icon.isHidden ? 9 : 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            // A long profile name is cut short, so a row of them still fits.
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 130)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(describing)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        guard chosen else { return }
        NSColor.labelColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?() }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
    override func accessibilityValue() -> Any? { chosen ? 1 : 0 }
}

/// The heading of a day: what day it is and how many pages are listed under it. It stays at the top of the list
/// while its pages scroll by.
private final class HistoryDayCell: NSView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("historyDay")
        title.font = .systemFont(ofSize: 13, weight: .bold)
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        for view in [title, subtitle, count] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.lineBreakMode = .byTruncatingTail
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            subtitle.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 7),
            subtitle.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -8),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            count.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ day: HistoryListing.Day, searching: Bool, now: Date, calendar: Calendar) {
        title.stringValue = HistoryDayName.title(day.date, now: now, calendar: calendar)
        subtitle.stringValue = HistoryDayName.subtitle(day.date, now: now, calendar: calendar) ?? ""
        count.stringValue = searching ? (day.count == 1 ? "1 match" : "\(day.count) matches") : PaletteCommand.counted(day.count, "page")
        setAccessibilityLabel([title.stringValue, subtitle.stringValue, count.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The row of a day's heading. Pinned to the top of the list, it covers the pages passing under it with the same
/// glass the palette is made of, so it stays legible and seems to have nothing behind it.
private final class HistoryDayRowView: NSTableRowView {
    private var glass: NSVisualEffectView?

    override var isOpaque: Bool { false }

    override var isFloating: Bool {
        didSet {
            guard isFloating != oldValue else { return }
            if isFloating, glass == nil {
                let view = NSVisualEffectView(frame: bounds)
                view.material = .popover
                view.blendingMode = .behindWindow
                view.state = .active
                view.autoresizingMask = [.width, .height]
                addSubview(view, positioned: .below, relativeTo: subviews.first)
                glass = view
            }
            glass?.isHidden = !isFloating
        }
    }

    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSeparator(in dirtyRect: NSRect) {}
}

/// One page of a day: when it was last visited then, its icon, title and address, and the browser it was visited in.
private final class HistoryEntryCell: NSView {
    private let time = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let browsers = NSStackView()
    var url: String?
    /// Room for the longest time the person's clock writes, such as "10:48 PM".
    private static let timeWidth: CGFloat = {
        let late = Calendar.current.date(bySettingHour: 22, minute: 48, second: 0, of: Date()) ?? Date()
        let text = HistoryDayName.time(late, calendar: .current) as NSString
        return ceil(text.size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]).width) + 4
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("historyEntry")
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        time.textColor = .secondaryLabelColor
        time.alignment = .right
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        icon.imageScaling = .scaleProportionallyUpOrDown
        browsers.orientation = .horizontal
        browsers.spacing = -4
        for view in [time, icon, title, detail, browsers] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        browsers.setContentCompressionResistancePriority(.required, for: .horizontal)
        browsers.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            time.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            time.widthAnchor.constraint(equalToConstant: Self.timeWidth),
            time.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            icon.leadingAnchor.constraint(equalTo: time.trailingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            title.trailingAnchor.constraint(lessThanOrEqualTo: browsers.leadingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: browsers.leadingAnchor, constant: -8),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 0),
            browsers.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            browsers.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ entry: HistoryEntry, words: [String], open: Bool, image: NSImage?, now: Date, calendar: Calendar, dark: Bool) {
        url = entry.url
        time.stringValue = HistoryDayName.time(entry.time, calendar: calendar)
        title.attributedStringValue = Self.marked(entry.shownTitle, words: words, dark: dark)
        let visits = entry.visits > 1 ? " · \(entry.visits) visits" : ""
        detail.stringValue = (open ? "Open tab · " : "") + HistoryText.address(entry.url) + visits
        setIcon(image)
        for view in browsers.arrangedSubviews { view.removeFromSuperview() }
        for kind in entry.browsers.prefix(3) {
            let badge = NSImageView()
            badge.image = BrowserIcon.image(kind) ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            badge.imageScaling = .scaleProportionallyUpOrDown
            badge.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([badge.widthAnchor.constraint(equalToConstant: 15), badge.heightAnchor.constraint(equalToConstant: 15)])
            browsers.addArrangedSubview(badge)
        }
        let day = HistoryDayName.full(entry.day, now: now, calendar: calendar)
        let places = entry.browsers.count > 1 ? entry.browsers.map(BrowserIcon.name).joined(separator: " and ") : entry.profile
        toolTip = entry.shownTitle + "\n" + entry.url + "\n\(day) at \(time.stringValue) in \(places)"
            + (entry.visits > 1 ? ", \(entry.visits) visits that day" : "")
        setAccessibilityElement(true)
        setAccessibilityLabel("\(entry.shownTitle), \(day) at \(time.stringValue), \(places)")
    }

    func setIcon(_ image: NSImage?) {
        icon.image = image ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.contentTintColor = image == nil ? .secondaryLabelColor : nil
    }

    /// The title with the words searched for picked out, whatever their case or accents.
    static func marked(_ text: String, words: [String], dark: Bool) -> NSAttributedString {
        let marked = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor
        ])
        for found in HistoryText.ranges(of: words, in: text) {
            marked.addAttributes([.foregroundColor: HistoryTint.color(dark: dark), .font: NSFont.systemFont(ofSize: 13, weight: .bold)], range: found)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        marked.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: marked.length))
        return marked
    }
}

/// What `history` opens over the results: every browser's history as one list of days. A calendar on the left
/// shows which days have pages; on the right each day's pages follow its heading, newest first, with the time of
/// the last visit and the browser. Typing searches titles and addresses, Tab keeps the list to one browser and
/// Option+Tab to one of its profiles, the person's own first, and the arrow keys walk the pages and, with Option,
/// the days.
final class HistoryPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private static let dayHeight: CGFloat = 30
    private static let entryHeight: CGFloat = 40
    private static let chipHeight: CGFloat = 20
    /// Between the browsers' chips and their profiles', and between the chips and the list.
    private static let profilesGap: CGFloat = 3
    private static let listGap: CGFloat = 7

    /// The selection, the search or the browser changed.
    var onChange: (() -> Void)?
    /// A page was clicked.
    var onOpen: (() -> Void)?
    var favicon: ((String) -> NSImage?)?
    var requestFavicon: ((String, @escaping (NSImage?) -> Void) -> Void)?
    /// Whether a page is open in a tab now, which Enter then switches to.
    var isOpen: ((String) -> Bool)?

    /// What is searched for.
    var query = "" { didSet { if query != oldValue { relist(keeping: false) } } }
    /// The browser the list is kept to; nil lists every browser's pages.
    private(set) var source: HistoryProfile.Kind?
    /// The one profile of that browser, or the one space of Zen, the list is kept to, by its id; nil lists all of
    /// the browser's history.
    private(set) var profile: String?
    /// Where the palette was opened, which tells the profile or space the person is in.
    var here: HistoryHere? {
        didSet {
            guard here != oldValue, let timeline else { return }
            front = here.flatMap(timeline.profile(at:))
            buildChips()
            describe()
        }
    }
    /// The profile or space the person is in, once history is read, where the browser in front has any.
    private var front: HistoryTimeline.Profile?
    /// The profiles that could not be read, or only in part.
    private(set) var unread: [String] = []
    /// Nil while history is being read.
    private var timeline: HistoryTimeline?
    private var listing = HistoryListing.empty
    private var words: [String] = []
    private var now = Date()
    private var calendar = Calendar.current
    /// Whether the panel is scrolling the list itself, to show a row, and not the person.
    private var revealing = false
    /// Where the list stood when the panel last put it somewhere or last followed the person there.
    private var followedTop: CGFloat = 0

    private let days = HistoryCalendarView()
    private let chips = NSStackView()
    /// The chosen browser's profiles, under its chip, while it has more than one.
    private let profileChips = NSStackView()
    /// Holds the profiles under their browser's chip, as far as the row has room for them there.
    private var profilesLeading: NSLayoutConstraint?
    private var listTop: NSLayoutConstraint!
    private let summary = NSTextField(labelWithString: "")
    private let table = PassiveTableView()
    private let scroll = NSScrollView()
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let keys = KeyHintsView()

    /// The page Enter opens.
    var selected: HistoryEntry? { listing.entry(at: table.selectedRow) }
    /// Whether history has been read.
    var loaded: Bool { timeline != nil }
    /// How many pages are listed, on how many days.
    var counts: (pages: Int, days: Int) { (listing.count, listing.days.count) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        days.onPick = { [weak self] day in self?.go(to: day) }
        chips.orientation = .horizontal
        chips.spacing = 2
        profileChips.orientation = .horizontal
        profileChips.spacing = 2
        profileChips.isHidden = true
        summary.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        summary.textColor = .secondaryLabelColor
        summary.alignment = .right
        summary.lineBreakMode = .byTruncatingHead
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page"))
        table.addTableColumn(column)
        table.headerView = nil
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.floatsGroupRows = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.setAccessibilityLabel("History")
        scroll.drawsBackground = false
        // No scroll bar: the bar beside the calendar's weeks already shows where the list is, and a click on a day
        // goes there. With a mouse attached the system's own would stand as a black strip on the glass.
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        for view in [days, chips, profileChips, summary, scroll, empty, keys] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chips.setContentCompressionResistancePriority(.required, for: .horizontal)
        listTop = scroll.topAnchor.constraint(equalTo: chips.bottomAnchor, constant: Self.listGap)
        NSLayoutConstraint.activate([
            days.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            days.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            chips.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            chips.heightAnchor.constraint(equalToConstant: Self.chipHeight),
            chips.leadingAnchor.constraint(equalTo: days.trailingAnchor, constant: 16),
            summary.centerYAnchor.constraint(equalTo: chips.centerYAnchor),
            summary.leadingAnchor.constraint(greaterThanOrEqualTo: chips.trailingAnchor, constant: 10),
            summary.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            profileChips.leadingAnchor.constraint(greaterThanOrEqualTo: chips.leadingAnchor),
            profileChips.topAnchor.constraint(equalTo: chips.bottomAnchor, constant: Self.profilesGap),
            profileChips.heightAnchor.constraint(equalToConstant: Self.chipHeight),
            // More profiles than the row has room for under their browser begin further left, and then are named
            // shorter.
            profileChips.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            listTop,
            scroll.leadingAnchor.constraint(equalTo: days.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: keys.topAnchor, constant: -6),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -40),
            keys.leadingAnchor.constraint(equalTo: chips.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            keys.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
        buildChips()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: Contents

    /// Opens on every browser's history, which is still to be read, searching for `query`.
    func show(query: String, now: Date, calendar: Calendar = .current) {
        timeline = nil
        unread = []
        source = nil
        profile = nil
        front = nil
        self.now = now
        self.calendar = calendar
        days.set(now: now, calendar: calendar)
        self.query = query
        buildChips()
        relist(keeping: false)
    }

    /// Lists the history read. A selection made in an earlier reading stays on its page; one still on the first
    /// page, with the list at its top, goes to what is now the first page, as when the panel opens.
    func set(_ timeline: HistoryTimeline, unread: [String], now: Date) {
        let untouched = table.selectedRow == listing.row(from: -1, step: 1) && scroll.contentView.bounds.minY < 0.5
        let fresh = self.timeline == nil || untouched
        self.timeline = timeline
        self.unread = unread
        self.now = now
        days.set(now: now, calendar: calendar)
        if let source, !timeline.browsers.contains(source) {
            self.source = nil
            profile = nil
        }
        if let profile, timeline.byProfile[profile] == nil { self.profile = nil }
        front = here.flatMap(timeline.profile(at:))
        buildChips()
        relist(keeping: !fresh)
    }

    /// Lets go of the history read, which can be large.
    func clear() {
        timeline = nil
        listing = .empty
        words = []
        unread = []
        table.reloadData()
        days.counts = [:]
        days.selected = nil
        days.inView = nil
    }

    private func relist(keeping: Bool) {
        let kept = keeping ? selected : nil
        words = HistoryText.words(query)
        listing = timeline?.listing(query: query, browser: source, profile: profile) ?? .empty
        table.reloadData()
        days.counts = Dictionary(listing.days.map { ($0.date, $0.count) }, uniquingKeysWith: +)
        let row = kept.flatMap { page in listing.rows.indices.first { listing.entry(at: $0).map { $0.url == page.url && $0.day == page.day } ?? false } }
        if let row { select(row) } else {
            scrollList(to: 0)
            select(listing.row(from: -1, step: 1) ?? -1)
        }
        describe()
        noteInView()
        onChange?()
    }

    /// The browser whose pages are listed: the one chosen, or the only one with history.
    private var listedBrowser: HistoryProfile.Kind? {
        source ?? (timeline?.browsers.count == 1 ? timeline?.browsers.first : nil)
    }

    /// The profiles or spaces to choose between: those of the browser listed, the person's own first. None where
    /// the browser's history is all one piece.
    private var offered: [HistoryTimeline.Profile] {
        guard let timeline, let kind = listedBrowser else { return [] }
        return timeline.parts(of: kind, from: front)
    }

    private func buildChips() {
        for view in chips.arrangedSubviews + profileChips.arrangedSubviews { view.removeFromSuperview() }
        let browsers = timeline?.browsers ?? []
        // With one browser there is nothing to choose between.
        let kinds: [HistoryProfile.Kind?] = browsers.count > 1 ? [nil] + browsers.map { $0 } : browsers.map { $0 }
        for kind in kinds {
            let chip = HistoryChip(kind: kind)
            chip.chosen = kind == source || browsers.count == 1
            chip.onPress = { [weak self] in self?.setSource(kind) }
            chips.addArrangedSubview(chip)
        }
        let profiles = offered
        for (index, one) in profiles.enumerated() {
            let chip = HistoryChip(profile: one, front: one == front)
            chip.chosen = one.id == profile
            // A press on the chosen profile lets go of it, back to all the browser's.
            chip.onPress = { [weak self] in self?.setProfile(self?.profile == one.id ? nil : one.id) }
            if index == 0 { profileChips.addArrangedSubview(Self.branch()) }
            profileChips.addArrangedSubview(chip)
        }
        profileChips.isHidden = profiles.isEmpty
        listTop.constant = Self.listGap + (profiles.isEmpty ? 0 : Self.profilesGap + Self.chipHeight)
        profilesLeading?.isActive = false
        let browser = chips.arrangedSubviews.first { ($0 as? HistoryChip)?.chosen == true } ?? chips
        let under = profileChips.leadingAnchor.constraint(equalTo: browser.leadingAnchor)
        // Weaker than a name's hold on its own width, so the row moves left before any name is cut short.
        under.priority = NSLayoutConstraint.Priority(200)
        under.isActive = true
        profilesLeading = under
    }

    /// The small arrow before a browser's profiles, which says they belong to the chip above.
    private static func branch() -> NSView {
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "arrow.turn.down.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        arrow.contentTintColor = .secondaryLabelColor
        arrow.setAccessibilityElement(false)
        arrow.translatesAutoresizingMaskIntoConstraints = false
        arrow.widthAnchor.constraint(equalToConstant: 16).isActive = true
        return arrow
    }

    private func setSource(_ kind: HistoryProfile.Kind?) {
        guard let timeline else { return }
        // The browser already listed, as the only one with history always is, is pressed to list all its profiles
        // again.
        guard timeline.browsers.count > 1 else { return setProfile(nil) }
        guard kind != source || profile != nil else { return }
        source = kind
        profile = nil
        buildChips()
        relist(keeping: true)
    }

    private func setProfile(_ id: String?) {
        guard id != profile else { return }
        profile = id
        for case let chip as HistoryChip in profileChips.arrangedSubviews { chip.chosen = chip.profile == id }
        relist(keeping: true)
    }

    private func describe() {
        let searching = !words.isEmpty
        let number = { (count: Int) in NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal) }
        if timeline == nil {
            summary.stringValue = ""
            empty.stringValue = "Reading history…"
        } else if timeline?.merged.isEmpty == true {
            summary.stringValue = ""
            empty.stringValue = unread.isEmpty ? "No browser has history from the last six months"
                : "Tab Scout could not read any browser's history.\nIt needs Full Disk Access, which Settings › Setup shows how to give."
        } else {
            let pages = listing.count == 1 ? (searching ? "1 match" : "1 page") : "\(number(listing.count)) \(searching ? "matches" : "pages")"
            summary.stringValue = listing.rows.isEmpty ? "" : "\(pages) · \(PaletteCommand.counted(listing.days.count, "day"))"
            let chosen = profile.flatMap { id in timeline?.profiles.first { $0.id == id } }
            let named = chosen?.name ?? source.map(BrowserIcon.name)
            let place = named.map { $0 + "'s history" } ?? "history"
            let elsewhere = chosen != nil ? "\n⌥ Tab looks in the next \(chosen?.within == nil ? "profile" : "space")"
                : source != nil ? "\nTab looks in the next browser" : ""
            empty.stringValue = searching ? "No page in \(place) has \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}" + elsewhere
                : "No pages in \(place)"
        }
        empty.isHidden = !listing.rows.isEmpty
        var hints: [(cap: String, label: String)] = listing.rows.isEmpty ? [] : [("return", "open"), ("⌥ ↑ ↓", "day")]
        if (timeline?.browsers.count ?? 0) > 1 { hints.append(("tab", "browser")) }
        if listedBrowser == nil, let front {
            // A browser whose history is one piece is itself where the person is.
            let alone = timeline?.parts(of: front.kind).contains(front) == true
            hints.append(("⌥ tab", !alone ? "this browser" : front.within == nil ? "this profile" : "this space"))
        } else if !offered.isEmpty {
            hints.append(("⌥ tab", offered.allSatisfy { $0.within != nil } ? "space" : "profile"))
        }
        keys.keys = hints + [("esc", "back")]
        setAccessibilityLabel("History: \(summary.stringValue)")
    }

    // MARK: Moving

    func moveSelection(by step: Int) {
        if let row = listing.row(from: table.selectedRow, step: step) { select(row) }
    }

    /// Goes to the first page of the day before, for a positive step, or after, with the day's heading on top.
    func moveDay(by step: Int) {
        if let row = listing.rowOfDay(from: table.selectedRow, step: step) { select(row, dayOnTop: true) }
    }

    /// Keeps the list to the next browser, after the last one to every browser again.
    func cycleSource(by step: Int) {
        guard let browsers = timeline?.browsers, browsers.count > 1 else { return }
        let choices: [HistoryProfile.Kind?] = [nil] + browsers.map { $0 }
        let current = choices.firstIndex(of: source) ?? 0
        setSource(choices[((current + step) % choices.count + choices.count) % choices.count])
    }

    /// Keeps the list to the next profile, or the next of Zen's spaces, of the browser listed, after the last one to
    /// all of them again. From every browser's history it goes straight to where the person is: their profile or
    /// space, or their browser when its history is all one piece.
    func cycleProfile(by step: Int) {
        guard let timeline else { return }
        guard listedBrowser != nil else {
            guard let front else { return }
            source = front.kind
            profile = timeline.parts(of: front.kind).contains(front) ? front.id : nil
            buildChips()
            return relist(keeping: true)
        }
        let choices: [String?] = [nil] + offered.map { $0.id }
        guard choices.count > 1 else { return }
        let current = choices.firstIndex(of: profile) ?? 0
        setProfile(choices[((current + step) % choices.count + choices.count) % choices.count])
    }

    private func go(to day: Date) {
        if let row = listing.row(ofDay: day) { select(row, dayOnTop: true) }
    }

    private func select(_ row: Int, dayOnTop: Bool = false) {
        guard listing.entry(at: row) != nil else {
            table.deselectAll(nil)
            days.selected = nil
            return
        }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        reveal(row, dayOnTop: dayOnTop)
        days.selected = listing.day(at: row)?.date
        onChange?()
    }

    /// Scrolls just far enough to show a row clear of the heading pinned to the top; a day's first page brings its
    /// heading along. A day gone to starts at the top, where its heading is.
    private func reveal(_ row: Int, dayOnTop: Bool) {
        layoutSubtreeIfNeeded()
        let rect = table.rect(ofRow: row)
        let visible = scroll.contentView.bounds
        var top = visible.minY
        let pinned = Self.dayHeight + table.intercellSpacing.height
        if dayOnTop, let heading = listing.day(at: row)?.row {
            top = table.rect(ofRow: heading).minY
        } else if rect.minY < visible.minY + pinned { top = rect.minY - pinned } else if rect.maxY > visible.maxY { top = rect.maxY - visible.height }
        top = max(0, min(top, table.rect(ofRow: table.numberOfRows - 1).maxY - visible.height))
        guard abs(top - visible.minY) > 0.5 else { return }
        scrollList(to: top)
    }

    /// Scrolls the list for the panel's own reasons, which the calendar's ring does not follow: it already marks
    /// the day of the page being shown.
    private func scrollList(to top: CGFloat) {
        revealing = true
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
        revealing = false
        followedTop = scroll.contentView.bounds.minY
    }

    @objc private func scrolled(_ note: Notification) {
        noteInView()
        let top = scroll.contentView.bounds.minY
        guard !revealing, abs(top - followedTop) > 0.5 else { return }
        followedTop = top
        followScroll()
    }

    /// As the person scrolls, the calendar's ring goes to the day whose heading is on top, and a selection that has
    /// left the view comes back in at the edge it left by, so the footer and Enter are always about a page in sight
    /// and the arrow keys carry on from there.
    private func followScroll() {
        let visible = scroll.contentView.bounds
        let rows = table.rows(in: visible)
        guard rows.length > 0, let top = listing.day(at: rows.location) else { return }
        days.selected = top.date
        let selected = table.selectedRow
        guard selected >= 0 else { return }
        let rect = table.rect(ofRow: selected)
        // Rows are clear of the heading pinned to the top from here down.
        let clear = visible.minY + Self.dayHeight
        let inSight = rows.location..<(rows.location + rows.length)
        var row: Int?
        if rect.midY < clear {
            row = inSight.first { listing.entry(at: $0) != nil && table.rect(ofRow: $0).minY >= clear - 3 }
        } else if rect.midY > visible.maxY {
            row = inSight.last { listing.entry(at: $0) != nil && table.rect(ofRow: $0).maxY <= visible.maxY + 3 }
        }
        guard let row, row != selected else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        onChange?()
    }

    /// Scrolls the list as the person's fingers would, for a preview picture of what follows a scroll.
    func scrollAsPerson(by distance: CGFloat) {
        layoutSubtreeIfNeeded()
        let visible = scroll.contentView.bounds
        let top = max(0, min(visible.minY + distance, table.rect(ofRow: table.numberOfRows - 1).maxY - visible.height))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Puts the calendar's ring where it is going at once, for a still picture.
    func settle() { days.settle() }

    /// Tells the calendar which days the list shows.
    private func noteInView() {
        let rows = table.rows(in: scroll.contentView.bounds)
        guard rows.length > 0, let newest = listing.day(at: rows.location)?.date,
              let oldest = listing.day(at: rows.location + rows.length - 1)?.date, oldest <= newest else {
            days.inView = nil
            return
        }
        days.inView = oldest...newest
    }

    @objc private func clicked(_ sender: Any?) {
        guard listing.entry(at: table.clickedRow) != nil else { return }
        select(table.clickedRow)
        onOpen?()
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { listing.rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if listing.rows.indices.contains(row), case .day = listing.rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { listing.entry(at: row) != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if listing.rows.indices.contains(row), case .day = listing.rows[row] { return Self.dayHeight }
        return Self.entryHeight
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if listing.rows.indices.contains(row), case .day = listing.rows[row] { return HistoryDayRowView() }
        return SoftRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard listing.rows.indices.contains(row) else { return nil }
        switch listing.rows[row] {
        case .day(let index):
            let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("historyDay"), owner: self) as? HistoryDayCell ?? HistoryDayCell()
            cell.configure(listing.days[index], searching: !words.isEmpty, now: now, calendar: calendar)
            return cell
        case .entry(let index):
            let entry = listing.entries[index]
            let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("historyEntry"), owner: self) as? HistoryEntryCell ?? HistoryEntryCell()
            let url = entry.url
            cell.configure(entry, words: words, open: isOpen?(url) ?? false, image: favicon?(url), now: now, calendar: calendar, dark: isDark)
            if favicon?(url) == nil {
                requestFavicon?(url) { [weak cell] image in
                    guard let cell, cell.url == url, let image else { return }
                    cell.setIcon(image)
                }
            }
            return cell
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !listing.rows.isEmpty { table.reloadData() }
    }
}

extension HistoryTimeline {
    /// A made-up half year of history in three browsers, for looking at the panel in a preview. Chrome has the
    /// profiles named, as the preview's places do.
    static func sample(now: Date, calendar: Calendar = .current, chrome: [String] = ["Personal", "Work"], spaces: [String] = [],
                       busy: Int = 1) -> HistoryTimeline {
        let pages: [(String, String)] = [
            ("apple/swift: The Swift Programming Language", "https://github.com/apple/swift"),
            ("Typed throws - Evolution - Swift Forums", "https://forums.swift.org/t/typed-throws/71234"),
            ("NSTableView | Apple Developer Documentation", "https://developer.apple.com/documentation/appkit/nstableview"),
            ("Hacker News", "https://news.ycombinator.com/"), ("Inbox (3) - Gmail", "https://mail.google.com/mail/u/0/"),
            ("Linear - Sprint 42", "https://linear.app/team/cycle/42"), ("Onboarding v3 - Figma", "https://www.figma.com/file/onboarding-v3"),
            ("Q4 planning - Notion", "https://www.notion.so/q4-planning"), ("Żółw błotny – Wikipedia", "https://pl.wikipedia.org/wiki/Żółw_błotny"),
            ("How do floating group rows work? - Stack Overflow", "https://stackoverflow.com/questions/2841/floating-group-rows"),
            ("WWDC Session 10087: What's new in AppKit - YouTube", "https://www.youtube.com/watch?v=10087"),
            ("Lisbon apartments - Booking.com", "https://www.booking.com/city/pt/lisbon.html"), ("r/MacOS", "https://www.reddit.com/r/MacOS/"),
            ("Offsite agenda - Google Docs", "https://docs.google.com/document/d/offsite/edit"), ("The Verge", "https://www.theverge.com/"),
            ("ACT-142 Checkout flow - Jira", "https://acme.atlassian.net/browse/ACT-142"), ("Pull request #482 · acme/web", "https://github.com/acme/web/pull/482"),
            ("Swift.org - Documentation", "https://www.swift.org/documentation/"), ("USB-C hub - Amazon.com", "https://www.amazon.com/dp/B0HUB"),
            ("", "https://cdn.example.com/reports/2026/q3-summary.pdf"), ("Zen Browser - Release notes", "https://zen-browser.app/release-notes/"),
            ("Weather for Warsaw", "https://weather.example/warsaw"), ("Dark Sky Reserve map - OpenStreetMap", "https://www.openstreetmap.org/#map=9/49.2/20.1")
        ]
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(bound, 1)))
        }
        let profiles = chrome.enumerated().map { Profile(id: $0.offset == 0 ? "chrome:Default" : "chrome:Profile \($0.offset)", kind: .chrome, name: "Chrome – " + $0.element) }
        let zen = Profile(id: "zen:a1.default", kind: .zen, name: "Zen – Default")
        let sources = [Profile(id: "safari", kind: .safari, name: "Safari")] + profiles + [zen]
        var folders = sources.map { _ in HistoryDayFolder(calendar: calendar) }
        // Zen's spaces, as the palette's own sample names them. Zen has only noted where a page was visited for
        // some weeks, so their pages end there.
        let within = spaces.map { Profile(id: Profile.id(ofSpace: "{" + $0 + "}", in: zen.id), kind: .zen, name: "Zen – " + $0, within: zen.id) }
        var inSpaces = within.map { _ in HistoryDayFolder(calendar: calendar) }
        let today = calendar.startOfDay(for: now)
        for back in 0..<150 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let weekend = calendar.isDateInWeekend(day)
            // Some days are quiet, a few are busy, and a holiday week has nothing.
            // `busy` times the visits, to as many times the pages, shows how a long history lists.
            let visits = ((40...47).contains(back) ? 0 : weekend ? next(9) : 6 + next(30) + (next(6) == 0 ? 30 : 0)) * busy
            // Today's visits are all behind the present moment.
            let span = back == 0 ? max(Int(now.timeIntervalSince(today) / 60), 1) : 14 * 60
            let minutes = (0..<visits).map { _ in (back == 0 ? 0 : 7 * 60 + 30) + next(span) }.sorted(by: >)
            for minute in minutes {
                let time = day.addingTimeInterval(Double(minute) * 60)
                guard time <= now else { continue }
                var page = pages[next(pages.count)]
                if busy > 1 { page.1 += "?v=\(next(busy * 40))" }
                // Safari most often, then Chrome, its later profiles more than its first, then Zen.
                let browser = next(7)
                let source = browser < 3 || profiles.isEmpty ? 0 : browser < 6 ? 1 + max(next(profiles.count), next(profiles.count)) : sources.count - 1
                let space = source == sources.count - 1 && back < 24 && !within.isEmpty ? next(within.count) : nil
                let name = space.map { within[$0].name } ?? sources[source].name
                folders[source].add(url: page.1, title: page.0, at: time, browser: sources[source].kind, profile: name)
                if let space { inSpaces[space].add(url: page.1, title: page.0, at: time, browser: .zen, profile: name) }
            }
        }
        // Each folder takes its visits newest first, as a browser's history is read.
        return HistoryTimeline(sources.indices.map { (sources[$0], folders[$0].entries) } + within.indices.map { (within[$0], inSpaces[$0].entries) })
    }
}
