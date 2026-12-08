import Foundation
import SQLite3

/// One page on one day: its last visit that day, how often it was visited then, and in which browsers.
struct HistoryEntry: Equatable {
    let url: String
    var title: String
    /// The last visit of the day.
    let time: Date
    /// The start of the day it was visited on.
    let day: Date
    /// Visits that day.
    var visits: Int
    /// The browsers it was visited in that day, the one of the last visit first.
    var browsers: [HistoryProfile.Kind]
    /// The profile of the last visit, such as "Chrome – Work".
    let profile: String
    /// The title and the address as typed text is compared with them.
    let folded: String

    /// The title, or the address for a page that has none.
    var shownTitle: String { title.isEmpty ? HistoryText.address(url) : title }
}

enum HistoryText {
    /// Lowercase and without accents, as `HistoryIdentity.query` makes each letter, in storage a search can scan
    /// directly. Text is folded letter by letter, which `ranges` counts on, and what a letter outside ASCII folds to
    /// is asked of the system once and then remembered: asking it for every title is what made a long history
    /// slow to read.
    static func fold(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) {
            var folded = text.lowercased()
            folded.makeContiguousUTF8()
            return folded
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        lock.lock()
        defer { lock.unlock() }
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                let byte = UInt8(scalar.value)
                bytes.append(byte >= 65 && byte <= 90 ? byte + 32 : byte)
            } else if let known = letters[scalar.value] {
                bytes.append(contentsOf: known)
            } else {
                let made = folded(scalar)
                letters[scalar.value] = made
                bytes.append(contentsOf: made)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// History is folded on the queue that reads it while typed words are folded on the main thread.
    private static let lock = NSLock()
    private static var letters: [UInt32: [UInt8]] = [:]

    /// What one letter outside ASCII folds to: a space for any kind of space, nothing for an accent written on its
    /// own after its letter, and else what the system makes of it, such as "z" for "Ż" and "ss" for "ß".
    private static func folded(_ scalar: Unicode.Scalar) -> [UInt8] {
        if scalar.properties.isWhitespace { return [32] }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark: return []
        default: return Array(HistoryIdentity.query(String(scalar)).utf8)
        }
    }

    /// The words every listed page must contain.
    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// "github.com/apple/swift" for "https://www.github.com/apple/swift/", with letters an address must encode
    /// written as letters again, so "wiki/Żółw" is read and found as that.
    static func address(_ url: String) -> String {
        var text = Substring(url)
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) { text = text.dropFirst(scheme.count) }
        if text.hasPrefix("www.") { text = text.dropFirst(4) }
        if text.hasSuffix("/") { text = text.dropLast() }
        return text.removingPercentEncoding ?? String(text)
    }

    /// Where `words`, folded as `words(_:)` gives them, stand in `text` as it is written, in UTF-16 units, so
    /// that "zolw" is found in "Żółw". Each character is folded by itself, which is what tells where in the
    /// written text a folded match begins and ends.
    static func ranges(of words: [String], in text: String) -> [NSRange] {
        var folded: [UInt8] = []
        // For each folded byte, the character it came from.
        var origin: [Int] = []
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            let piece = character.isASCII ? character.lowercased() : fold(String(character))
            folded.append(contentsOf: piece.utf8)
            origin.append(contentsOf: repeatElement(index, count: piece.utf8.count))
        }
        // Where each character begins in UTF-16, and where the last one ends.
        var starts = [0]
        for character in characters { starts.append(starts[starts.count - 1] + character.utf16.count) }
        var found: [NSRange] = []
        for word in words.map({ Array($0.utf8) }) where !word.isEmpty && word.count <= folded.count {
            var from = 0
            while from + word.count <= folded.count {
                guard folded[from..<(from + word.count)].elementsEqual(word) else { from += 1; continue }
                let first = origin[from], last = origin[from + word.count - 1]
                found.append(NSRange(location: starts[first], length: starts[last + 1] - starts[first]))
                from += word.count
            }
        }
        return found
    }

    static func contains(_ folded: String, _ word: [UInt8]) -> Bool {
        folded.utf8.withContiguousStorageIfAvailable { text in
            word.withUnsafeBufferPointer { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
        } ?? folded.contains(String(decoding: word, as: UTF8.self))
    }
}

/// Collapses visits into one entry per page and day. Visits arrive newest first, as a browser's history is read,
/// so each day's pages are together and only one day's are kept at hand.
struct HistoryDayFolder {
    private let calendar: Calendar
    private var day = DateInterval(start: .distantPast, duration: 0)
    private var seen: [String: Int] = [:]
    private(set) var entries: [HistoryEntry] = []

    init(calendar: Calendar) { self.calendar = calendar }

    mutating func add(url: String, title: String, at time: Date, browser: HistoryProfile.Kind, profile: String) {
        guard let address = HistoryIdentity.url(url) else { return }
        if time < day.start || time >= day.end {
            day = calendar.dateInterval(of: .day, for: time) ?? DateInterval(start: time, duration: 86_400)
            seen.removeAll(keepingCapacity: true)
        }
        if let known = seen[address] {
            entries[known].visits += 1
            return
        }
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        seen[address] = entries.count
        entries.append(HistoryEntry(url: address, title: title, time: time, day: day.start, visits: 1, browsers: [browser],
                                    profile: profile, folded: HistoryText.fold(title + " " + HistoryText.address(address))))
    }
}

/// Where the palette was opened: the browser in front, and what is known of which of its profiles is in front.
struct HistoryHere: Equatable {
    let kind: HistoryProfile.Kind
    /// The profile as history names it, such as "chrome:Profile 1", where the browser says which one is in front.
    var profile: String?
    /// The profile's name as the browser's own menu shows it, where that is all that is known.
    var name: String?
    /// Zen's identifier of the space in front, where Zen has several.
    var space: String?
    /// The page in the front tab, which the profile in front visited last.
    var page: String?
}

/// The browsing history of every browser as one list of days, newest first.
struct HistoryTimeline {
    /// One profile with history, or one of a Zen profile's spaces.
    struct Profile: Equatable {
        /// As `HistoryProfile` names it: "safari", "chrome:Profile 1", "zen:a1.default". A space's is its
        /// profile's and its own: "zen:a1.default/{…}".
        let id: String
        let kind: HistoryProfile.Kind
        /// With its browser, such as "Chrome – Work".
        let name: String
        /// For a space, the id of the profile whose history its pages are part of.
        var within: String? = nil

        static func id(ofSpace space: String, in profile: String) -> String { profile + "/" + space }

        /// Without its browser, to stand beside the browser's other profiles: "Work". A profile named after the
        /// browser alone, as Safari's first is, is the default one.
        var label: String {
            guard let dash = name.range(of: " – ") else { return "Default" }
            let own = name[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            return own.isEmpty ? "Default" : own
        }
    }

    /// How many visits are read from each profile, newest first.
    static let maximumRows = 200_000

    /// One entry per page and day, whichever browsers it was visited in.
    let merged: [HistoryEntry]
    /// One entry per page and day in each browser.
    let byBrowser: [HistoryProfile.Kind: [HistoryEntry]]
    /// The profiles with any history, in the order they were read in, which is each browser's own, each of Zen's
    /// followed by its spaces.
    let profiles: [Profile]
    /// One entry per page and day in each profile and each space, by its `id`.
    let byProfile: [String: [HistoryEntry]]
    /// The browsers with any history, in the order they are always listed in.
    var browsers: [HistoryProfile.Kind] { Self.order.filter { byBrowser[$0]?.isEmpty == false } }

    static let order: [HistoryProfile.Kind] = [.safari, .chrome, .firefox, .zen]
    static let empty = HistoryTimeline([[HistoryEntry]]())

    /// Each profile's entries without saying which profile: it is known by the name its entries carry.
    init(_ parts: [[HistoryEntry]]) {
        self.init(parts.compactMap { entries in
            entries.first.map { first in
                let kind = first.browsers.first ?? .safari
                return (Profile(id: kind.rawValue + ":" + first.profile, kind: kind, name: first.profile), entries)
            }
        })
    }

    /// `parts` are the entries of each profile read, and again those of each space of it that can be told. Two
    /// profiles of one browser may hold the same page on the same day, and so may two browsers.
    init(_ parts: [(profile: Profile, entries: [HistoryEntry])]) {
        let newestFirst = { (one: HistoryEntry, other: HistoryEntry) in one.time == other.time ? one.url < other.url : one.time > other.time }
        var profiles: [Profile] = []
        var byProfile: [String: [HistoryEntry]] = [:]
        for part in parts where !part.entries.isEmpty {
            let known = byProfile[part.profile.id] ?? []
            if known.isEmpty { profiles.append(part.profile) }
            byProfile[part.profile.id] = Self.collapse((known + part.entries).sorted(by: newestFirst))
        }
        self.profiles = profiles
        self.byProfile = byProfile
        // A space's pages are in its profile's history already.
        let all = parts.filter { $0.profile.within == nil }.flatMap(\.entries).sorted(by: newestFirst)
        var byBrowser: [HistoryProfile.Kind: [HistoryEntry]] = [:]
        for kind in Self.order {
            let own = profiles.filter { $0.kind == kind && $0.within == nil }
            // A browser with one profile lists what that profile does.
            let listed = own.count == 1 ? byProfile[own[0].id] ?? [] : Self.collapse(all.filter { $0.browsers.first == kind })
            if !listed.isEmpty { byBrowser[kind] = listed }
        }
        self.byBrowser = byBrowser
        merged = byBrowser.count == 1 ? byBrowser.values.first ?? [] : Self.collapse(all)
    }

    /// A browser's profiles with history, in its own order, without their spaces.
    func profiles(of kind: HistoryProfile.Kind) -> [Profile] { profiles.filter { $0.kind == kind && $0.within == nil } }

    /// What of a browser's history can be listed alone, in its own order: its profiles when it has several, and
    /// after each of Zen's the spaces whose pages can be told. Empty where the history is all one piece.
    func parts(of kind: HistoryProfile.Kind) -> [Profile] {
        let own = profiles(of: kind)
        return own.flatMap { profile in (own.count > 1 ? [profile] : []) + profiles.filter { $0.within == profile.id } }
    }

    /// The profile or the space the person is in, as well as can be told: Zen's space in front when its pages can
    /// be told, else the profile the browser names, else the browser's only one, else the one that visited the page
    /// in front last, and failing all that the one visited last. Nil where the browser in front has no history.
    func profile(at here: HistoryHere) -> Profile? {
        let own = profiles(of: here.kind)
        if let space = here.space {
            let ids = own.map { Profile.id(ofSpace: space, in: $0.id) }
            if let known = profiles.first(where: { $0.within != nil && ids.contains($0.id) }) { return known }
        }
        if let known = own.first(where: { $0.id == here.profile }) { return known }
        guard own.count > 1 else { return own.first }
        if let name = here.name, let named = own.first(where: { $0.label == name }) { return named }
        // When a profile last visited a page, or any page: its entries are newest first.
        let last = { (profile: Profile, page: String?) -> Date? in
            let entries = byProfile[profile.id] ?? []
            guard let page else { return entries.first?.time }
            return entries.first { $0.url == page }?.time
        }
        if let page = here.page.flatMap(HistoryIdentity.url),
           let visited = own.compactMap({ profile in last(profile, page).map { (profile, $0) } }).max(by: { $0.1 < $1.1 }) {
            return visited.0
        }
        return own.max { (last($0, nil) ?? .distantPast) < (last($1, nil) ?? .distantPast) }
    }

    /// A browser's parts as they are offered: its own order, begun at the one the person is in when it is one of
    /// them, as the places are listed from the one in front.
    func parts(of kind: HistoryProfile.Kind, from front: Profile?) -> [Profile] {
        let own = parts(of: kind)
        guard let front, let start = own.firstIndex(of: front) else { return own }
        return Array(own[start...] + own[..<start])
    }

    /// One entry per page and day from entries sorted newest first: the latest stands, with the visits of all and
    /// every browser they name.
    private static func collapse(_ sorted: [HistoryEntry]) -> [HistoryEntry] {
        var result: [HistoryEntry] = []
        result.reserveCapacity(sorted.count)
        var day = Date.distantFuture
        var seen: [String: Int] = [:]
        for entry in sorted {
            if entry.day != day {
                day = entry.day
                seen.removeAll(keepingCapacity: true)
            }
            if let known = seen[entry.url] {
                result[known].visits += entry.visits
                if result[known].title.isEmpty { result[known].title = entry.title }
                for browser in entry.browsers where !result[known].browsers.contains(browser) { result[known].browsers.append(browser) }
            } else {
                seen[entry.url] = result.count
                result.append(entry)
            }
        }
        return result
    }

    /// The pages whose title or address holds every word of `query`, under their days: those of the profile or
    /// space with the id `profile`, else those of `browser`, else every browser's.
    func listing(query: String, browser: HistoryProfile.Kind? = nil, profile: String? = nil) -> HistoryListing {
        let source = profile.map { byProfile[$0] ?? [] } ?? browser.map { byBrowser[$0] ?? [] } ?? merged
        let words = HistoryText.words(query).map { Array($0.utf8) }
        var rows: [HistoryListing.Row] = []
        var days: [HistoryListing.Day] = []
        var count = 0
        for (index, entry) in source.enumerated() {
            guard words.allSatisfy({ HistoryText.contains(entry.folded, $0) }) else { continue }
            if days.last?.date != entry.day {
                days.append(HistoryListing.Day(date: entry.day, count: 0, row: rows.count))
                rows.append(.day(days.count - 1))
            }
            days[days.count - 1].count += 1
            rows.append(.entry(index))
            count += 1
        }
        return HistoryListing(entries: source, rows: rows, days: days, count: count)
    }
}

/// What the history panel lists: day headings, each followed by that day's pages, newest first.
struct HistoryListing {
    enum Row: Equatable {
        /// A heading, by its place in `days`.
        case day(Int)
        /// A page, by its place in `entries`.
        case entry(Int)
    }

    struct Day: Equatable {
        let date: Date
        /// The pages listed under it.
        var count: Int
        /// Where its heading is among the rows.
        let row: Int
    }

    /// Every page the rows may name, listed or not.
    let entries: [HistoryEntry]
    let rows: [Row]
    let days: [Day]
    /// How many pages are listed.
    let count: Int

    static let empty = HistoryListing(entries: [], rows: [], days: [], count: 0)

    func entry(at row: Int) -> HistoryEntry? {
        guard rows.indices.contains(row), case .entry(let index) = rows[row] else { return nil }
        return entries[index]
    }

    /// The day a row belongs to: its own for a heading, the one above it for a page.
    func day(at row: Int) -> Day? {
        guard rows.indices.contains(row) else { return nil }
        if case .day(let index) = rows[row] { return days[index] }
        // Headings are sorted by row, so the last one at or above the row is its day.
        var low = 0, high = days.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if days[middle].row <= row { low = middle } else { high = middle - 1 }
        }
        return days.indices.contains(low) ? days[low] : nil
    }

    /// The page `step` pages on from `row`, headings skipped; the first page when no row is selected.
    func row(from row: Int, step: Int) -> Int? {
        guard rows.indices.contains(row) else { return rows.indices.first { entry(at: $0) != nil } }
        var candidate = row + step
        while rows.indices.contains(candidate) {
            if entry(at: candidate) != nil { return candidate }
            candidate += step
        }
        return entry(at: row) != nil ? row : nil
    }

    /// The first page of the day `step` days on from the one `row` is in: earlier days for a positive step, later
    /// ones for a negative step. Going to a later day from the middle of a day stops at that day's first page
    /// before leaving it, and past the last day there is nowhere to go.
    func rowOfDay(from row: Int, step: Int) -> Int? {
        guard let current = day(at: row), let index = days.firstIndex(of: current) else { return days.first.map { $0.row + 1 } }
        if step < 0, row > current.row + 1 { return current.row + 1 }
        let target = min(max(index + step, 0), days.count - 1)
        return target == index ? row : days[target].row + 1
    }

    /// Where the first page of `date` is, if any of that day's pages is listed.
    func row(ofDay date: Date) -> Int? {
        days.first { $0.date == date }.map { $0.row + 1 }
    }
}

/// How strongly a day shows on the calendar: 0 without pages, then 1 to 4 by which quarter of the days with pages it
/// is in, so that a few very busy days do not leave every other day faint.
enum HistoryHeat {
    /// The counts a day must reach for levels 2, 3 and 4.
    static func steps(_ counts: [Int]) -> [Int] {
        let sorted = counts.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return [] }
        return [1, 2, 3].map { sorted[min(sorted.count * $0 / 4, sorted.count - 1)] }
    }

    /// Days with equally many pages are all at the top level, as when a search finds one page on each.
    static func level(_ count: Int, steps: [Int]) -> Int {
        count <= 0 ? 0 : 1 + steps.filter { count >= $0 }.count
    }
}

/// How a day is named above its pages.
enum HistoryDayName {
    /// "Today", "Yesterday", or the day in full, such as "Saturday, 5 December", with the year when it is another.
    static func title(_ day: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let today = calendar.startOfDay(for: now)
        if calendar.isDate(day, inSameDayAs: today) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return full(day, now: now, calendar: calendar, locale: locale)
    }

    /// The date beside "Today" and "Yesterday"; other days already are their date.
    static func subtitle(_ day: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String? {
        let title = title(day, now: now, calendar: calendar, locale: locale)
        let date = full(day, now: now, calendar: calendar, locale: locale)
        return title == date ? nil : date
    }

    static func full(_ day: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        return format(day, sameYear ? "EEEEdMMMM" : "EEEEdMMMMy", calendar: calendar, locale: locale)
    }

    /// The hour and minute of a visit, as the person's clock shows them.
    static func time(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        format(date, "jmm", calendar: calendar, locale: locale)
    }

    static func format(_ date: Date, _ template: String, calendar: Calendar, locale: Locale) -> String {
        let key = "\(template)|\(locale.identifier)|\(calendar.timeZone.identifier)"
        let formatter: DateFormatter
        if let cached = formatters[key] { formatter = cached } else {
            formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            formatters[key] = formatter
        }
        return formatter.string(from: date)
    }

    /// Only the main thread names days.
    private static var formatters: [String: DateFormatter] = [:]
}

/// What reading every browser's history found.
struct HistoryTimelineRead {
    var timeline = HistoryTimeline.empty
    /// The names of the profiles that could not be read, or only in part.
    var failed: [String] = []
    /// How many profiles were read.
    var read = 0
}

extension BrowserHistory {
    /// Chrome marks the visit a chain of redirects ends on; the pages passed through on the way are not marked.
    private static let chromeChainEnd: Int64 = 0x2000_0000

    /// What reading one profile found.
    struct ProfilePages {
        /// The profile's pages, one entry per page and day, and after them those of each of its spaces that can
        /// be told.
        var parts: [(profile: HistoryTimeline.Profile, entries: [HistoryEntry])] = []
        /// The profile's name when it could not be read, or only in part.
        var failed: String?
    }

    /// Reads every profile's visits of the last half year, Safari's own included, leaving out those in `excluded`.
    /// It keeps nothing between reads and copies each database into a folder of its own, so it may run beside
    /// HistoryStore's reads on another queue.
    func timeline(excluding excluded: Set<String>, now: Date, calendar: Calendar = .current) -> HistoryTimelineRead {
        var result = HistoryTimelineRead()
        var parts: [(profile: HistoryTimeline.Profile, entries: [HistoryEntry])] = []
        let found = profiles()
        let zenProfiles = found.filter { $0.kind == .zen }.count
        for profile in found where !excluded.contains(profile.id) {
            guard let pages = pages(of: profile, zenProfiles: zenProfiles, now: now, calendar: calendar) else { continue }
            if let failed = pages.failed { result.failed.append(failed) } else { result.read += 1 }
            parts += pages.parts
        }
        result.timeline = HistoryTimeline(parts)
        return result
    }

    /// One profile's visits of the last half year as pages by day. Nil for Safari's own profile where Safari was
    /// never used: it is always listed, and having nothing to read there is not a failure, while a file macOS
    /// will not show without Full Disk Access is. `zenProfiles` is how many profiles Zen has, which decides how the
    /// pages of a space are named.
    func pages(of profile: HistoryProfile, zenProfiles: Int, now: Date, calendar: Calendar) -> ProfilePages? {
        if profile.id == HistoryProfile.safariID, Self.isMissing(profile.history) { return nil }
        var result = ProfilePages()
        var folder = HistoryDayFolder(calendar: calendar)
        let add = { (url: String, title: String, time: Date) in
            folder.add(url: url, title: title, at: time, browser: profile.kind, profile: profile.name)
        }
        // Zen's spaces by their containers. A page visited in one is named after the space, as "Zen – Work",
        // and with several Zen profiles after both.
        let spaces = profile.kind == .zen ? Self.zenSpaces(beside: profile.history) : []
        let names = Dictionary(uniqueKeysWithValues: spaces.map { space in
            (space.container, zenProfiles == 1 ? "Zen – " + space.name : profile.name + " · " + space.name)
        })
        var folders = names.mapValues { _ in HistoryDayFolder(calendar: calendar) }
        do {
            switch profile.kind {
            case .safari: try Self.safariVisits(at: profile.history, now: now, each: add)
            case .chrome: try withCopy(of: profile.history) { try Self.chromeVisits(at: $0, now: now, each: add) }
            case .firefox, .zen:
                try withCopy(of: profile.history) { copy in
                    try Self.firefoxVisits(at: copy, now: now) { url, title, time, container in
                        let name = names[container] ?? profile.name
                        folder.add(url: url, title: title, at: time, browser: profile.kind, profile: name)
                        folders[container]?.add(url: url, title: title, at: time, browser: profile.kind, profile: name)
                    }
                }
            }
        } catch {
            // A read that ran out of time still found the latest visits, which are listed; the profile is
            // named either way, so that its missing days are explained.
            result.failed = folder.entries.isEmpty ? profile.name : profile.name + " (in part)"
        }
        result.parts.append((HistoryTimeline.Profile(id: profile.id, kind: profile.kind, name: profile.name), folder.entries))
        for space in spaces {
            let id = HistoryTimeline.Profile.id(ofSpace: space.id, in: profile.id)
            result.parts.append((HistoryTimeline.Profile(id: id, kind: profile.kind, name: names[space.container] ?? space.name, within: profile.id),
                                 folders[space.container]?.entries ?? []))
        }
        return result
    }

    /// Whether there is certainly no file at `url`; false too when macOS will not say.
    private static func isMissing(_ url: URL) -> Bool {
        do {
            _ = try url.resourceValues(forKeys: [.isRegularFileKey])
            return false
        } catch { return (error as NSError).code == NSFileReadNoSuchFileError }
    }

    /// Safari notes a page that only led on to another by naming where it led. Older databases, which lack that
    /// note, list every visit.
    static func safariVisits(at url: URL, now: Date, each: (String, String, Date) -> Void) throws {
        func read(_ filter: String) throws {
            try HistoryStore.query(url, sql: """
                SELECT items.url, COALESCE(visits.title, ''), visits.visit_time
                FROM history_visits AS visits JOIN history_items AS items ON items.id = visits.history_item
                WHERE visits.visit_time >= ? AND visits.visit_time <= ?\(filter)
                ORDER BY visits.visit_time DESC, visits.id DESC LIMIT ?
                """, bind: { statement in
                sqlite3_bind_double(statement, 1, now.addingTimeInterval(-HistoryStore.retention).timeIntervalSinceReferenceDate)
                sqlite3_bind_double(statement, 2, now.timeIntervalSinceReferenceDate)
                sqlite3_bind_int(statement, 3, Int32(HistoryTimeline.maximumRows))
            }, row: { statement in
                guard let rawURL = sqlite3_column_text(statement, 0), let rawTitle = sqlite3_column_text(statement, 1) else { return }
                let time = sqlite3_column_double(statement, 2)
                guard time.isFinite else { return }
                each(String(cString: rawURL), String(cString: rawTitle), Date(timeIntervalSinceReferenceDate: time))
            })
        }
        do { try read(" AND visits.redirect_destination IS NULL") } catch HistoryError.invalidDatabase { try read("") }
    }

    /// Pages loaded inside frames of another page, and pages only passed through on the way to another, are not
    /// pages the person visited; Chrome's own history leaves them out the same way.
    static func chromeVisits(at url: URL, now: Date, each: (String, String, Date) -> Void) throws {
        try HistoryStore.query(url, readOnly: false, sql: """
            SELECT urls.url, COALESCE(urls.title, ''), visits.visit_time
            FROM visits JOIN urls ON urls.id = visits.url
            WHERE visits.visit_time >= ? AND visits.visit_time <= ? AND (visits.transition & 255) NOT IN (3, 4)
                  AND (visits.transition & ?) != 0
            ORDER BY visits.visit_time DESC, visits.id DESC LIMIT ?
            """, bind: { statement in
            sqlite3_bind_int64(statement, 1, chromeTime(now.addingTimeInterval(-HistoryStore.retention)))
            sqlite3_bind_int64(statement, 2, chromeTime(now))
            sqlite3_bind_int64(statement, 3, chromeChainEnd)
            sqlite3_bind_int(statement, 4, Int32(HistoryTimeline.maximumRows))
        }, row: { statement in
            guard let rawURL = sqlite3_column_text(statement, 0), let rawTitle = sqlite3_column_text(statement, 1) else { return }
            each(String(cString: rawURL), String(cString: rawTitle), date(chromeTime: sqlite3_column_int64(statement, 2)))
        })
    }

    /// The spaces of the Zen profile whose history is at `history` whose pages can be told from the rest, in Zen's
    /// order. Zen keeps one history for all its spaces and notes with each visit the container it was made in, not
    /// the space, so a space is known by its container: one that shares its container with another space, or has
    /// none, cannot be singled out.
    static func zenSpaces(beside history: URL) -> [ZenSpace] {
        let file = history.deletingLastPathComponent().appendingPathComponent("zen-sessions.jsonlz4")
        // Zen saves its session every few seconds while it is used, and unwrapping it takes longer than reading the
        // history. Spaces and their containers hardly ever change, so a session read in the last minutes will do.
        guard let session = ZenSessionFile.shared.session(at: file, within: 300) else { return [] }
        return session.spaces.filter { space in
            space.container > 0 && session.spaces.filter { $0.container == space.container }.count == 1
        }
    }

    /// Firefox hides the pages it only passed through itself, and frames and downloads are left out as ever. Each
    /// visit comes with the number of the container it was made in, 0 for none. Zen has noted that since late 2026;
    /// a database without the note, as Firefox's own is, reads as no container throughout.
    static func firefoxVisits(at url: URL, now: Date, each: (String, String, Date, Int) -> Void) throws {
        var any = false
        func read(_ container: String) throws {
            try HistoryStore.query(url, readOnly: false, sql: """
                SELECT moz_places.url, COALESCE(moz_places.title, ''), moz_historyvisits.visit_date, \(container)
                FROM moz_historyvisits JOIN moz_places ON moz_places.id = moz_historyvisits.place_id
                WHERE moz_historyvisits.visit_date >= ? AND moz_historyvisits.visit_date <= ?
                      AND moz_places.hidden = 0 AND moz_historyvisits.visit_type NOT IN (4, 7, 8)
                ORDER BY moz_historyvisits.visit_date DESC, moz_historyvisits.id DESC LIMIT ?
                """, bind: { statement in
                sqlite3_bind_int64(statement, 1, firefoxTime(now.addingTimeInterval(-HistoryStore.retention)))
                sqlite3_bind_int64(statement, 2, firefoxTime(now))
                sqlite3_bind_int(statement, 3, Int32(HistoryTimeline.maximumRows))
            }, row: { statement in
                guard let rawURL = sqlite3_column_text(statement, 0), let rawTitle = sqlite3_column_text(statement, 1) else { return }
                let time = sqlite3_column_int64(statement, 2)
                any = true
                each(String(cString: rawURL), String(cString: rawTitle),
                     Date(timeIntervalSince1970: Double(time / 1_000_000) + Double(time % 1_000_000) / 1_000_000),
                     Int(sqlite3_column_int64(statement, 3)))
            })
        }
        // Only a read that found nothing is tried again, so no visit is ever counted twice.
        do { try read("moz_historyvisits.userContextId") } catch HistoryError.invalidDatabase where !any { try read("0") }
    }
}

/// What tells whether a browser has written to a history file since it was read: when the file, and the journal or
/// write-ahead log beside it, were last changed, and how large they are.
struct HistoryFileStamp: Equatable {
    struct File: Equatable {
        var modified: Date?
        var size: Int?
    }

    var files: [File]
    /// Whether there is a history file to tell anything about.
    var isKnown: Bool { files.first?.modified != nil }

    init(of url: URL) {
        files = ["", "-wal", "-journal"].map { suffix in
            // A new URL each time: one that is kept remembers what it was told before.
            let values = try? URL(fileURLWithPath: url.path + suffix).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return File(modified: values?.contentModificationDate, size: values?.fileSize)
        }
    }
}

/// Reads the timeline for the history panel and remembers each profile's pages. Opening the panel again then lists
/// what was read last at once, and only the profiles a browser has written to since are read again: the browsers
/// not in use cost nothing. What is remembered is a few megabytes for a long history and is let go with `forget()`.
/// Only one queue may use it.
final class HistoryTimelineReader {
    typealias Part = (profile: HistoryTimeline.Profile, entries: [HistoryEntry])

    private struct Kept {
        let stamp: HistoryFileStamp
        var parts: [Part]
    }

    private let history: BrowserHistory
    /// The pages of each profile read whole, by the profile's id.
    private var kept: [String: Kept] = [:]
    /// What the last reading was of and found beside the pages kept: the profiles left out, those listed in their
    /// order, and those that could not be read.
    private var last: (excluded: Set<String>, order: [String], failed: [String])?
    /// The time zone the kept pages' days were cut in, and how many profiles Zen had, which names its spaces' pages.
    private var zone: TimeZone?
    private var zenProfiles = 0

    init(history: BrowserHistory) { self.history = history }

    /// Lets go of everything remembered.
    func forget() {
        kept = [:]
        last = nil
    }

    /// The timeline as it was last read, without looking at any browser's files. Nil before the first reading, and
    /// when the last one was of other profiles or cut the days in another time zone.
    func remembered(excluding excluded: Set<String>, now: Date, calendar: Calendar = .current) -> HistoryTimelineRead? {
        guard let last, last.excluded == excluded, zone == calendar.timeZone else { return nil }
        let limit = now.addingTimeInterval(-HistoryStore.retention)
        var result = HistoryTimelineRead()
        result.failed = last.failed
        var parts: [Part] = []
        for id in last.order {
            guard let known = kept[id] else { continue }
            parts += known.parts.map { ($0.profile, Self.trim($0.entries, to: limit)) }
            result.read += 1
        }
        result.timeline = HistoryTimeline(parts)
        return result
    }

    /// Reads every profile as `BrowserHistory.timeline` does, taking from memory those whose files are as they were
    /// when last read. `changed` says whether anything differs from what `remembered` gives.
    func read(excluding excluded: Set<String>, now: Date, calendar: Calendar = .current) -> (read: HistoryTimelineRead, changed: Bool) {
        let found = history.profiles()
        let zen = found.filter { $0.kind == .zen }.count
        if zone != calendar.timeZone || zenProfiles != zen { forget() }
        zone = calendar.timeZone
        zenProfiles = zen
        let limit = now.addingTimeInterval(-HistoryStore.retention)
        var changed = last?.excluded != excluded
        var result = HistoryTimelineRead()
        var parts: [Part] = []
        var order: [String] = []
        for profile in found where !excluded.contains(profile.id) {
            // Taken before reading, so that what a browser writes meanwhile is seen as a change next time.
            let stamp = HistoryFileStamp(of: profile.history)
            if stamp.isKnown, var known = kept[profile.id], known.stamp == stamp {
                for index in known.parts.indices {
                    let trimmed = Self.trim(known.parts[index].entries, to: limit)
                    if trimmed.count != known.parts[index].entries.count { changed = true }
                    known.parts[index].entries = trimmed
                }
                kept[profile.id] = known
                parts += known.parts
                order.append(profile.id)
                result.read += 1
                continue
            }
            guard let pages = history.pages(of: profile, zenProfiles: zen, now: now, calendar: calendar) else {
                if kept.removeValue(forKey: profile.id) != nil { changed = true }
                continue
            }
            order.append(profile.id)
            parts += pages.parts
            if let failed = pages.failed {
                // Only what was read whole is remembered; the rest is tried again next time. A profile that
                // cannot be read at all changes nothing by failing once more.
                if kept.removeValue(forKey: profile.id) != nil || pages.parts.contains(where: { !$0.entries.isEmpty }) { changed = true }
                result.failed.append(failed)
            } else {
                if !changed, !Self.same(kept[profile.id]?.parts, pages.parts) { changed = true }
                kept[profile.id] = Kept(stamp: stamp, parts: pages.parts)
                result.read += 1
            }
        }
        // Profiles that are gone, or have been turned off.
        for id in kept.keys where !order.contains(id) { kept[id] = nil }
        if last?.order != order || last?.failed != result.failed { changed = true }
        last = (excluded, order, result.failed)
        result.timeline = HistoryTimeline(parts)
        return (result, changed)
    }

    /// Entries are newest first, so those older than history is kept for are at the end.
    private static func trim(_ entries: [HistoryEntry], to limit: Date) -> [HistoryEntry] {
        guard let oldest = entries.last, oldest.time < limit else { return entries }
        return Array(entries.prefix { $0.time >= limit })
    }

    private static func same(_ one: [Part]?, _ other: [Part]) -> Bool {
        guard let one, one.count == other.count else { return false }
        return zip(one, other).allSatisfy { $0.profile == $1.profile && $0.entries == $1.entries }
    }
}
