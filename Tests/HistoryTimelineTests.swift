import Compression
import Foundation
import SQLite3

/// A SQLite file shaped like a browser's history, filled with the statements given.
func database(_ url: URL, _ statements: [String]) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var handle: OpaquePointer?
    precondition(sqlite3_open(url.path, &handle) == SQLITE_OK)
    for sql in statements { precondition(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "Fixture SQL failed: \(sql)") }
    sqlite3_close(handle)
}

/// `contents` as Firefox and Zen save their session files.
func sessionFile(_ contents: String) -> Data {
    let text = Data(contents.utf8)
    var block = Data(count: text.count + 64)
    let written = block.withUnsafeMutableBytes { target in
        text.withUnsafeBytes { source in
            compression_encode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, target.count,
                                      source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_LZ4_RAW)
        }
    }
    precondition(written > 0, "The fixture could not be compressed")
    let size = UInt32(text.count)
    return MozLz4.magic + Data([UInt8(size & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size >> 16 & 0xFF), UInt8(size >> 24)]) + block.prefix(written)
}

@main
struct HistoryTimelineTests {
    static var checks = 0
    /// Friday 15 January 2027, 09:00 in Warsaw.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()
    static let british = Locale(identifier: "en_GB")

    static func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    static func main() {
        folding()
        let timeline = merging()
        listing(timeline)
        profiles(timeline)
        spaces()
        walking(timeline)
        naming()
        reading()
        speed()
        print("HistoryTimelineTests: \(checks) checks passed")
    }

    static func folding() {
        var folder = HistoryDayFolder(calendar: calendar)
        folder.add(url: "https://swift.org/blog/", title: " Swift Blog ", at: ago(1), browser: .safari, profile: "Safari")
        folder.add(url: "https://SWIFT.org:443/blog/", title: "Swift Blog", at: ago(2), browser: .safari, profile: "Safari")
        folder.add(url: "about:blank", title: "Blank", at: ago(2), browser: .safari, profile: "Safari")
        // 00:30 and 23:30 either side of midnight in Warsaw are an hour apart and on different days.
        folder.add(url: "https://swift.org/blog/", title: "Swift Blog", at: ago(8.5), browser: .safari, profile: "Safari")
        folder.add(url: "https://swift.org/blog/", title: "Swift Blog", at: ago(9.5), browser: .safari, profile: "Safari")
        let entries = folder.entries
        expect(entries.count == 2 && entries[0].visits == 3 && entries[1].visits == 1,
               "A page visited several times on one day is one entry that counts them, and one more on another day")
        expect(entries[0].time == ago(1) && entries[0].title == "Swift Blog" && entries[0].url == "https://swift.org/blog/",
               "The entry keeps the day's last visit, its title trimmed and its address as history identifies pages")
        expect(entries[0].day == calendar.startOfDay(for: now) && entries[1].day == calendar.startOfDay(for: ago(9.5))
               && entries[0].day != entries[1].day, "Days begin at the person's midnight, not at Greenwich's")
        expect(entries[0].folded == "swift blog swift.org/blog", "Title and address are kept ready to search, without the scheme")
        let found = { (words: String, text: String) in
            HistoryText.ranges(of: HistoryText.words(words), in: text).map { (text as NSString).substring(with: $0) }
        }
        expect(found("swift", "Swift.org – SWIFT forums") == ["Swift", "SWIFT"] && found("zolw blot", "Żółw błotny") == ["Żółw", "błot"]
               && found("x", "Swift").isEmpty && found("", "Swift").isEmpty,
               "The words searched for are found in a title as it is written, whatever its case and accents")
        expect(found("party", "🎉 Party 🎉 straße") == ["Party"] && found("strasse", "🎉 straße") == ["straße"],
               "Characters that take more room, or fold into more letters, do not shift what is found")
        let written = ["Żółw błotny – Wikipedia", "Crème brûlée · Straße", "ÅNGSTRÖM naïve café", "Ελληνικά ΣΟΦΟΣ", "日本語 テスト",
                       "“Quoted” … dash—dash", "İstanbul ﬁn", "Plain ASCII Title"]
        expect(written.allSatisfy { HistoryText.fold($0) == HistoryIdentity.query($0) },
               "Folding a text letter by letter gives what the system makes of the whole text")
        expect(HistoryText.fold("Z\u{307}o\u{301}łw") == "zolw" && HistoryText.fold("a\u{A0}b\u{2003}c") == "a b c" && HistoryText.fold("") == "",
               "An accent written after its letter is dropped with it, and any kind of space is a space")
        let steps = HistoryHeat.steps([1, 2, 3, 4, 5, 6, 7, 40, 0, 0])
        expect(steps == [3, 5, 7] && [0, 1, 3, 5, 7, 40].map { HistoryHeat.level($0, steps: steps) } == [0, 1, 2, 3, 4, 4],
               "Days are told apart by which quarter of the days with pages they are in, so one very busy day does not dim the rest")
        expect(HistoryHeat.level(1, steps: HistoryHeat.steps([1, 1, 1])) == 4 && HistoryHeat.steps([]).isEmpty
               && HistoryHeat.level(2, steps: []) == 1, "Days with equally many pages all show fully")
        expect(HistoryText.address("http://www.example.com/") == "example.com" && HistoryText.address("https://a.example/x/?q=1") == "a.example/x/?q=1",
               "An address is shown without its scheme, www. or closing slash")
        expect(HistoryText.address("https://pl.wikipedia.org/wiki/%C5%BB%C3%B3%C5%82w_b%C5%82otny") == "pl.wikipedia.org/wiki/Żółw_błotny"
               && HistoryText.address("https://a.example/100%") == "a.example/100%",
               "Encoded letters are written out, and an address that is not properly encoded stays as it is")
    }

    static func merging() -> HistoryTimeline {
        var safari = HistoryDayFolder(calendar: calendar)
        safari.add(url: "https://github.com/apple/swift", title: "apple/swift", at: ago(1), browser: .safari, profile: "Safari")
        safari.add(url: "https://example.com/zolw", title: "Żółw błotny – Wikipedia", at: ago(3), browser: .safari, profile: "Safari")
        safari.add(url: "https://news.example/today", title: "Morning news", at: ago(26), browser: .safari, profile: "Safari")
        safari.add(url: "https://old.example/", title: "Long ago", at: ago(24 * 40), browser: .safari, profile: "Safari")
        var work = HistoryDayFolder(calendar: calendar)
        work.add(url: "https://github.com/apple/swift", title: "apple/swift", at: ago(2), browser: .chrome, profile: "Chrome – Work")
        work.add(url: "https://github.com/apple/swift", title: "apple/swift", at: ago(2.5), browser: .chrome, profile: "Chrome – Work")
        work.add(url: "https://linear.app/team", title: "", at: ago(4), browser: .chrome, profile: "Chrome – Work")
        var home = HistoryDayFolder(calendar: calendar)
        home.add(url: "https://linear.app/team", title: "Linear", at: ago(5), browser: .chrome, profile: "Chrome – Personal")
        home.add(url: "https://github.com/apple/swift", title: "apple/swift", at: ago(27), browser: .chrome, profile: "Chrome – Personal")
        let timeline = HistoryTimeline([safari.entries, work.entries, home.entries])

        expect(timeline.browsers == [.safari, .chrome], "Only browsers with history are offered, always in the same order")
        expect(timeline.merged.map(\.url) == ["https://github.com/apple/swift", "https://example.com/zolw", "https://linear.app/team",
                                              "https://news.example/today", "https://github.com/apple/swift", "https://old.example/"],
               "Every browser's pages make one list, newest first, each page once a day")
        let swift = timeline.merged[0]
        expect(swift.browsers == [.safari, .chrome] && swift.visits == 3 && swift.time == ago(1) && swift.profile == "Safari",
               "A page visited in two browsers on one day names both, the last one first, and counts every visit")
        let chrome = timeline.byBrowser[.chrome] ?? []
        expect(chrome.map(\.url) == ["https://github.com/apple/swift", "https://linear.app/team", "https://github.com/apple/swift"]
               && chrome[0].time == ago(2) && chrome[0].visits == 2 && chrome[0].browsers == [.chrome],
               "A browser's own list keeps its own last visit and count")
        expect(chrome[1].visits == 2 && chrome[1].title == "Linear" && chrome[1].profile == "Chrome – Work",
               "Two profiles of one browser share a page's entry, which takes a title from whichever has one")
        expect(timeline.merged[2].shownTitle == "Linear" && HistoryTimeline([work.entries]).merged[1].shownTitle == "linear.app/team",
               "A page without a title is shown by its address")
        expect(HistoryTimeline.empty.merged.isEmpty && HistoryTimeline.empty.browsers.isEmpty, "No history lists nothing")
        return timeline
    }

    static func listing(_ timeline: HistoryTimeline) {
        let all = timeline.listing(query: "")
        let today = calendar.startOfDay(for: now)
        expect(all.rows == [.day(0), .entry(0), .entry(1), .entry(2), .day(1), .entry(3), .entry(4), .day(2), .entry(5)] && all.count == 6,
               "Each day's pages follow its heading")
        expect(all.days.map(\.count) == [3, 2, 1] && all.days.map(\.row) == [0, 4, 7] && all.days[0].date == today
               && all.days[1].date == calendar.date(byAdding: .day, value: -1, to: today),
               "A heading knows its day, how many pages it has and where it stands")
        let swift = timeline.listing(query: "  SWIFT apple ")
        expect(swift.count == 2 && swift.days.map(\.count) == [1, 1] && swift.entry(at: 1)?.time == ago(1) && swift.entry(at: 3)?.time == ago(27),
               "A search keeps the pages holding every word, whatever their case, still under their days")
        expect(timeline.listing(query: "zolw blotny").count == 1 && timeline.listing(query: "ŻÓŁW").count == 1,
               "Accents are ignored both ways")
        expect(timeline.listing(query: "linear.app").count == 1 && timeline.listing(query: "github.com/apple").count == 2,
               "An address finds its pages")
        expect(timeline.listing(query: "swift linear").rows.isEmpty && timeline.listing(query: "swift linear").days.isEmpty,
               "Words no single page holds find nothing, and no empty day is listed")
        let chrome = timeline.listing(query: "", browser: .chrome)
        expect(chrome.count == 3 && chrome.days.map(\.count) == [2, 1] && chrome.entry(at: 1)?.time == ago(2),
               "One browser's history lists only its pages, at its own times")
        expect(timeline.listing(query: "swift", browser: .safari).count == 1 && timeline.listing(query: "", browser: .zen).rows.isEmpty,
               "A search can be kept to one browser, and a browser without history lists nothing")
    }

    static func profiles(_ timeline: HistoryTimeline) {
        let work = "chrome:Chrome – Work", home = "chrome:Chrome – Personal"
        expect(timeline.profiles.map(\.id) == ["safari:Safari", work, home] && timeline.profiles(of: .chrome).map(\.label) == ["Work", "Personal"]
               && timeline.profiles(of: .safari).map(\.label) == ["Default"] && timeline.profiles(of: .zen).isEmpty,
               "Each browser's profiles with history are offered in its own order, named without the browser")
        let own = timeline.listing(query: "", profile: home)
        expect(own.count == 2 && own.days.map(\.count) == [1, 1] && own.entry(at: 1)?.title == "Linear" && own.entry(at: 1)?.visits == 1
               && own.entry(at: 3)?.time == ago(27), "One profile's history lists only its own pages, with its own visits and times")
        expect(timeline.listing(query: "swift", profile: work).count == 1 && timeline.listing(query: "linear", profile: work).entry(at: 1)?.shownTitle == "linear.app/team"
               && timeline.listing(query: "", profile: "chrome:gone").rows.isEmpty,
               "A search can be kept to one profile, and a profile without history lists nothing")
        expect(timeline.byProfile["safari:Safari"] == timeline.byBrowser[.safari], "A browser with one profile lists what that profile does")

        let chrome = { (here: HistoryHere) in timeline.profile(at: here)?.id }
        expect(chrome(HistoryHere(kind: .chrome, profile: home, name: "Work", page: "https://github.com/apple/swift")) == home,
               "The profile the browser says is in front is the person's own, whatever else points elsewhere")
        expect(chrome(HistoryHere(kind: .chrome, profile: "chrome-menu:Personal", name: "Personal")) == home,
               "A profile known only by its name in the browser's menu is found by that name")
        expect(timeline.profile(at: HistoryHere(kind: .safari))?.id == "safari:Safari" && timeline.profile(at: HistoryHere(kind: .zen)) == nil,
               "A browser's only profile is the person's own, and a browser without history has none")
        var one = HistoryDayFolder(calendar: calendar)
        one.add(url: "https://a.example/", title: "A", at: ago(1), browser: .firefox, profile: "Firefox – One")
        var two = HistoryDayFolder(calendar: calendar)
        two.add(url: "https://b.example/", title: "B", at: ago(2), browser: .firefox, profile: "Firefox – Two")
        two.add(url: "https://a.example/", title: "A", at: ago(50), browser: .firefox, profile: "Firefox – Two")
        let foxes = HistoryTimeline([one.entries, two.entries])
        let fox = { (page: String?) in foxes.profile(at: HistoryHere(kind: .firefox, page: page))?.label }
        expect(fox("https://b.example/") == "Two" && fox("https://a.example/") == "One",
               "Where the browser does not say, the profile that last visited the page in front is taken for the person's own")
        expect(fox("https://nowhere.example/") == "One" && fox(nil) == "One" && fox("not an address") == "One",
               "With no page to go by, it is the profile visited last")
        expect(timeline.parts(of: .chrome, from: timeline.profiles[2]).map(\.label) == ["Personal", "Work"]
               && timeline.parts(of: .chrome, from: timeline.profiles[0]).map(\.label) == ["Work", "Personal"]
               && timeline.parts(of: .chrome, from: nil).map(\.label) == ["Work", "Personal"],
               "A browser's profiles are offered from the person's own on, and in its own order when theirs is not among them")
        expect(timeline.parts(of: .safari).isEmpty && timeline.parts(of: .zen).isEmpty,
               "A browser with one profile, or without history, has nothing to choose between")
        let twice = HistoryTimeline([(foxes.profiles[0], one.entries), (foxes.profiles[0], two.entries)])
        expect(twice.profiles.count == 1 && twice.byProfile[foxes.profiles[0].id]?.map(\.url) == ["https://a.example/", "https://b.example/", "https://a.example/"],
               "Entries given twice for one profile make one profile")
    }

    /// Zen keeps one history for all its spaces; the pages of a space are part of its profile's.
    static func spaces() {
        typealias Profile = HistoryTimeline.Profile
        let zen = Profile(id: "zen:a1.default", kind: .zen, name: "Zen – Default")
        let home = Profile(id: "zen:a1.default/{home}", kind: .zen, name: "Zen – Home", within: zen.id)
        let work = Profile(id: "zen:a1.default/{work}", kind: .zen, name: "Zen – Work", within: zen.id)
        let idle = Profile(id: "zen:a1.default/{idle}", kind: .zen, name: "Zen – Idle", within: zen.id)
        var all = HistoryDayFolder(calendar: calendar), atHome = HistoryDayFolder(calendar: calendar), atWork = HistoryDayFolder(calendar: calendar)
        let visits: [(String, Double, Int)] = [("https://news.example/", 1, 1), ("https://jira.example/", 2, 2), ("https://news.example/", 3, 2),
                                               ("https://old.example/", 30, 0), ("https://jira.example/", 31, 2)]
        for (url, hours, space) in visits {
            let name = space == 1 ? home.name : space == 2 ? work.name : zen.name
            all.add(url: url, title: "", at: ago(hours), browser: .zen, profile: name)
            if space == 1 { atHome.add(url: url, title: "", at: ago(hours), browser: .zen, profile: name) }
            if space == 2 { atWork.add(url: url, title: "", at: ago(hours), browser: .zen, profile: name) }
        }
        var safari = HistoryDayFolder(calendar: calendar)
        safari.add(url: "https://news.example/", title: "News", at: ago(4), browser: .safari, profile: "Safari")
        let timeline = HistoryTimeline([(Profile(id: "safari", kind: .safari, name: "Safari"), safari.entries), (zen, all.entries),
                                        (home, atHome.entries), (work, atWork.entries), (idle, [])])
        expect(timeline.profiles == [Profile(id: "safari", kind: .safari, name: "Safari"), zen, home, work]
               && timeline.profiles(of: .zen) == [zen] && timeline.parts(of: .zen) == [home, work] && work.label == "Work",
               "Zen's spaces with pages are offered under its one profile, which is the browser's chip itself")
        expect(timeline.byBrowser[.zen]?.map(\.visits) == [2, 1, 1, 1] && timeline.byBrowser[.zen] == timeline.byProfile[zen.id]
               && timeline.merged.first?.visits == 3 && timeline.merged.count == 4,
               "A space's pages are part of its profile's history and are not counted again")
        expect(timeline.byBrowser[.zen]?.map(\.profile) == ["Zen – Home", "Zen – Work", "Zen – Default", "Zen – Work"],
               "A page names the space it was last visited in that day, and the profile where no space is known")
        let own = timeline.listing(query: "", profile: work.id)
        expect(own.count == 3 && own.days.map(\.count) == [2, 1] && own.entry(at: 1)?.url == "https://jira.example/"
               && timeline.listing(query: "news", profile: work.id).count == 1 && timeline.listing(query: "old", profile: work.id).rows.isEmpty
               && timeline.listing(query: "", profile: home.id).count == 1,
               "A space lists the pages visited in it, and a search can be kept to it")
        let front = { (space: String?) in timeline.profile(at: HistoryHere(kind: .zen, space: space, page: "https://jira.example/")) }
        expect(front("{work}") == work && front("{home}") == home, "The space in front is the person's own")
        expect(front("{idle}") == zen && front("{gone}") == zen && front(nil) == zen,
               "A space whose pages cannot be told, or none, leaves the profile as where the person is")
        expect(timeline.parts(of: .zen, from: work) == [work, home] && timeline.parts(of: .zen, from: zen) == [home, work],
               "The spaces are offered from the one in front on")
        expect(timeline.profile(at: HistoryHere(kind: .safari, space: "{work}"))?.id == "safari", "A space belongs to Zen alone")

        let other = Profile(id: "zen:b2.work", kind: .zen, name: "Zen – Lab")
        let bench = Profile(id: "zen:b2.work/{bench}", kind: .zen, name: "Zen – Lab · Bench", within: other.id)
        var lab = HistoryDayFolder(calendar: calendar)
        lab.add(url: "https://lab.example/", title: "", at: ago(5), browser: .zen, profile: bench.name)
        let two = HistoryTimeline([(zen, all.entries), (home, atHome.entries), (other, lab.entries), (bench, lab.entries)])
        expect(two.parts(of: .zen) == [zen, home, other, bench] && two.byBrowser[.zen]?.count == 5 && bench.label == "Lab · Bench"
               && two.profile(at: HistoryHere(kind: .zen, space: "{bench}")) == bench,
               "With several Zen profiles each is offered, followed by its spaces")
        let single = HistoryTimeline([(zen, all.entries), (home, atHome.entries)])
        expect(single.parts(of: .zen) == [home] && single.browsers == [.zen] && single.merged == single.byProfile[zen.id],
               "One space whose pages can be told is still less than all of Zen's history, so it is offered")
    }

    static func walking(_ timeline: HistoryTimeline) {
        let all = timeline.listing(query: "")
        expect(all.row(from: -1, step: 1) == 1 && all.row(from: 1, step: 1) == 2 && all.row(from: 3, step: 1) == 5
               && all.row(from: 5, step: -1) == 3, "The arrow keys walk the pages and step over headings")
        expect(all.row(from: 1, step: -1) == 1 && all.row(from: 8, step: 1) == 8, "They stop at the first and the last page")
        expect(HistoryListing.empty.row(from: -1, step: 1) == nil, "With nothing listed there is nowhere to go")
        expect(all.rowOfDay(from: 2, step: 1) == 5 && all.rowOfDay(from: 5, step: 1) == 8 && all.rowOfDay(from: 8, step: 1) == 8,
               "A day forward in the list is a day back in time, to that day's first page, and the last day is the end")
        expect(all.rowOfDay(from: 6, step: -1) == 5 && all.rowOfDay(from: 5, step: -1) == 1 && all.rowOfDay(from: 1, step: -1) == 1,
               "Going the other way first reaches the top of the day, then the day after it")
        expect(all.day(at: 0)?.row == 0 && all.day(at: 3)?.row == 0 && all.day(at: 4)?.row == 4 && all.day(at: 8)?.row == 7
               && all.day(at: 9) == nil, "Every row belongs to the day above it")
        expect(all.row(ofDay: all.days[1].date) == 5 && all.row(ofDay: now) == nil, "A day is found by its date, when it has pages")
        expect(all.entry(at: 0) == nil && all.entry(at: 1)?.url == "https://github.com/apple/swift" && all.entry(at: 99) == nil,
               "Only page rows have a page")
    }

    static func naming() {
        let today = calendar.startOfDay(for: now)
        let day = { (back: Int) in calendar.date(byAdding: .day, value: -back, to: today)! }
        expect(HistoryDayName.title(today, now: now, calendar: calendar, locale: british) == "Today"
               && HistoryDayName.subtitle(today, now: now, calendar: calendar, locale: british) == "Friday 15 January",
               "Today is named so, with its date beside it")
        expect(HistoryDayName.title(day(1), now: now, calendar: calendar, locale: british) == "Yesterday"
               && HistoryDayName.subtitle(day(1), now: now, calendar: calendar, locale: british) == "Thursday 14 January",
               "So is yesterday")
        expect(HistoryDayName.title(day(2), now: now, calendar: calendar, locale: british) == "Wednesday 13 January"
               && HistoryDayName.subtitle(day(2), now: now, calendar: calendar, locale: british) == nil,
               "Any other day is its weekday and date")
        expect(HistoryDayName.title(day(20), now: now, calendar: calendar, locale: british) == "Saturday, 26 December 2026",
               "A day of another year says which")
        expect(HistoryDayName.title(day(2), now: now, calendar: calendar, locale: Locale(identifier: "en_US")) == "Wednesday, January 13",
               "Dates are written the way the person's region writes them")
        expect(HistoryDayName.time(ago(1.5), calendar: calendar, locale: british) == "07:30"
               && HistoryDayName.time(ago(1.5), calendar: calendar, locale: Locale(identifier: "en_US")).hasPrefix("7:30"),
               "Times follow the region's clock")
    }

    static func reading() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("TabScout-HistoryTimelineTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let scratch = home.appendingPathComponent("scratch", isDirectory: true)
        let apple = { (date: Date) in date.timeIntervalSinceReferenceDate }
        database(home.appendingPathComponent("Library/Safari/History.db"), [
            "CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER)",
            "CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT, redirect_source INTEGER, redirect_destination INTEGER)",
            "INSERT INTO history_items VALUES (1, 'https://short.example/abc', 1), (2, 'https://docs.example/guide', 2), (3, 'https://shared.example/', 1)",
            "INSERT INTO history_visits VALUES (1, 1, \(apple(ago(1))), '', NULL, 2)",
            "INSERT INTO history_visits VALUES (2, 2, \(apple(ago(1))), 'Guide', 1, NULL)",
            "INSERT INTO history_visits VALUES (3, 2, \(apple(ago(30))), 'Guide', NULL, NULL)",
            "INSERT INTO history_visits VALUES (4, 3, \(apple(ago(2))), 'Shared', NULL, NULL)",
            "INSERT INTO history_visits VALUES (5, 3, \(apple(now.addingTimeInterval(-HistoryStore.retention - 60))), 'Shared', NULL, NULL)"
        ])
        // A further Safari profile whose database is as older Safaris wrote it, without redirect notes.
        database(home.appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Safari/Profiles/OLD-1/History.db"), [
            "CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER)",
            "CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT)",
            "INSERT INTO history_items VALUES (1, 'https://plain.example/', 1)",
            "INSERT INTO history_visits VALUES (1, 1, \(apple(ago(3))), 'Plain')"
        ])
        let chrome = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        let chromeTime = { (date: Date) in BrowserHistory.chromeTime(date) }
        database(chrome.appendingPathComponent("Default/History"), [
            "CREATE TABLE urls(id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR)",
            "CREATE TABLE visits(id INTEGER PRIMARY KEY, url INTEGER NOT NULL, visit_time INTEGER NOT NULL, transition INTEGER DEFAULT 0 NOT NULL)",
            "INSERT INTO urls VALUES (1, 'https://t.example/hop', 'Hop'), (2, 'https://shared.example/', 'Shared'), (3, 'https://ads.example/frame', 'Ad'), (4, 'https://typed.example/', 'Typed')",
            // A link that starts a chain of redirects, the page the chain ends on, a frame, and an address typed.
            "INSERT INTO visits VALUES (1, 1, \(chromeTime(ago(4))), \(0x1000_0000 | Int64(0x8000_0000)))",
            "INSERT INTO visits VALUES (2, 2, \(chromeTime(ago(4))), \(0x2000_0000 | Int64(0x8000_0000)))",
            "INSERT INTO visits VALUES (3, 3, \(chromeTime(ago(4))), \(0x3000_0003))",
            "INSERT INTO visits VALUES (4, 4, \(chromeTime(ago(5))), \(0x3000_0001))"
        ])
        try! Data("not a database".utf8).write(to: {
            let broken = chrome.appendingPathComponent("Profile 1")
            try! FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
            return broken.appendingPathComponent("History")
        }())
        let fox = { (folder: String, page: String, title: String) in
            database(home.appendingPathComponent("Library/Application Support/\(folder)/Profiles/a1.default/places.sqlite"), [
                "CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR, hidden INTEGER DEFAULT 0 NOT NULL)",
                "CREATE TABLE moz_historyvisits(id INTEGER PRIMARY KEY, place_id INTEGER, visit_date INTEGER, visit_type INTEGER)",
                "INSERT INTO moz_places VALUES (1, '\(page)', '\(title)', 0), (2, 'https://hidden.example/', 'Hidden', 1), (3, 'https://file.example/a.zip', 'Zip', 0)",
                "INSERT INTO moz_historyvisits VALUES (1, 1, \(BrowserHistory.firefoxTime(ago(6))), 1), (2, 2, \(BrowserHistory.firefoxTime(ago(6))), 1), (3, 3, \(BrowserHistory.firefoxTime(ago(6))), 7)"
            ])
        }
        fox("Firefox", "https://fox.example/", "Fox")
        fox("zen", "https://calm.example/", "Calm")
        // A Zen that notes each visit's container, with a space for containers 7 and 2, two spaces sharing 5, and
        // one without a container.
        let spaced = home.appendingPathComponent("spaced")
        let folder = spaced.appendingPathComponent("Library/Application Support/zen/Profiles/z9.default")
        database(folder.appendingPathComponent("places.sqlite"), [
            "CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR, hidden INTEGER DEFAULT 0 NOT NULL)",
            "CREATE TABLE moz_historyvisits(id INTEGER PRIMARY KEY, place_id INTEGER, visit_date INTEGER, visit_type INTEGER, userContextId INTEGER NOT NULL DEFAULT 0)",
            "INSERT INTO moz_places VALUES (1, 'https://news.example/', 'News', 0), (2, 'https://jira.example/', 'Jira', 0), (3, 'https://old.example/', 'Old', 0), (4, 'https://both.example/', 'Both', 0)",
            "INSERT INTO moz_historyvisits VALUES (1, 1, \(BrowserHistory.firefoxTime(ago(1))), 1, 7), (2, 2, \(BrowserHistory.firefoxTime(ago(2))), 1, 2), "
                + "(3, 1, \(BrowserHistory.firefoxTime(ago(3))), 1, 2), (4, 3, \(BrowserHistory.firefoxTime(ago(4))), 1, 0), "
                + "(5, 4, \(BrowserHistory.firefoxTime(ago(5))), 1, 5), (6, 3, \(BrowserHistory.firefoxTime(ago(6))), 1, 9)"
        ])
        try! sessionFile("""
            {"spaces": [{"uuid": "{home}", "name": "Home", "containerTabId": 7}, {"uuid": "{work}", "name": "Work", "containerTabId": 2},
                        {"uuid": "{a}", "name": "A", "containerTabId": 5}, {"uuid": "{b}", "name": "B", "containerTabId": 5},
                        {"uuid": "{plain}", "name": "Plain", "containerTabId": 0}, {"uuid": "{idle}", "name": "Idle", "containerTabId": 4}], "tabs": []}
            """).write(to: folder.appendingPathComponent("zen-sessions.jsonlz4"))
        let zen = BrowserHistory(home: spaced, scratch: scratch).timeline(excluding: [], now: now, calendar: calendar).timeline
        expect(zen.profiles.map(\.id) == ["zen:z9.default", "zen:z9.default/{home}", "zen:z9.default/{work}"]
               && zen.parts(of: .zen).map(\.name) == ["Zen – Home", "Zen – Work"] && zen.parts(of: .zen).allSatisfy { $0.within == "zen:z9.default" },
               "Zen's spaces are read from its session, and those with a container of their own and pages are offered")
        expect(zen.listing(query: "", profile: "zen:z9.default/{work}").entries.map(\.url) == ["https://jira.example/", "https://news.example/"]
               && zen.listing(query: "", profile: "zen:z9.default/{home}").entries.map(\.url) == ["https://news.example/"],
               "A space lists the pages visited in its container")
        expect(zen.merged.map(\.url) == ["https://news.example/", "https://jira.example/", "https://old.example/", "https://both.example/"]
               && zen.merged.map(\.profile) == ["Zen – Home", "Zen – Work", "Zen – default", "Zen – default"] && zen.merged.map(\.visits) == [2, 1, 2, 1],
               "All of Zen's history is still one list, each page naming its space where one can be told")
        expect(BrowserHistory.zenSpaces(beside: folder.appendingPathComponent("places.sqlite")).map(\.name) == ["Home", "Work", "Idle"]
               && BrowserHistory.zenSpaces(beside: home.appendingPathComponent("Library/Application Support/zen/Profiles/a1.default/places.sqlite")).isEmpty,
               "Spaces sharing a container, or without one, cannot be told apart, and a profile without a session has none")

        let history = BrowserHistory(home: home, scratch: scratch)
        let read = history.timeline(excluding: [], now: now, calendar: calendar)
        let urls = { (kind: HistoryProfile.Kind) in (read.timeline.byBrowser[kind] ?? []).map(\.url) }
        expect(urls(.safari) == ["https://docs.example/guide", "https://shared.example/", "https://plain.example/", "https://docs.example/guide"],
               "Safari's own history and its further profiles are read, without pages that only led on to another, and a database without that note is read whole")
        expect(urls(.chrome) == ["https://shared.example/", "https://typed.example/"],
               "Chrome's history is read without frames and without the pages a redirect passed through")
        expect(urls(.firefox) == ["https://fox.example/"] && urls(.zen) == ["https://calm.example/"],
               "Firefox's and Zen's are read without hidden pages and downloads, also where no container is noted")
        expect(read.timeline.browsers == [.safari, .chrome, .firefox, .zen] && read.read == 5 && read.failed == ["Chrome – Profile 1"],
               "A profile that cannot be read is named while the rest are listed")
        expect(read.timeline.profiles.map(\.id) == ["safari", "safari:OLD-1", "chrome:Default", "firefox:a1.default", "zen:a1.default"]
               && read.timeline.profiles(of: .safari).map(\.label) == ["Default", "Profile 2"]
               && read.timeline.listing(query: "", profile: "safari:OLD-1").entry(at: 1)?.url == "https://plain.example/"
               && read.timeline.listing(query: "", profile: "safari").count == 3,
               "Each profile read is known by the name Settings gives it, and lists its own pages")
        let shared = read.timeline.merged.first { $0.url == "https://shared.example/" }
        expect(shared?.browsers == [.safari, .chrome] && shared?.visits == 2 && shared?.title == "Shared",
               "A page visited in Safari and in Chrome on one day is listed once, naming both")
        expect(!read.timeline.merged.contains { $0.time < now.addingTimeInterval(-HistoryStore.retention) },
               "Visits older than Tab Scout keeps history are left out")
        expect(((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []).isEmpty,
               "The copies of other browsers' databases are deleted after reading")
        let unused = BrowserHistory(home: home.appendingPathComponent("nobody"), scratch: scratch).timeline(excluding: [], now: now, calendar: calendar)
        expect(unused.read == 0 && unused.failed.isEmpty && unused.timeline.merged.isEmpty,
               "Where Safari was never used there is nothing to read, and nothing is reported as unreadable")
        let fewer = history.timeline(excluding: ["safari", "chrome:Default", "zen:a1.default"], now: now, calendar: calendar)
        expect(fewer.timeline.browsers == [.safari, .firefox] && fewer.timeline.merged.map(\.url) == ["https://plain.example/", "https://fox.example/"],
               "A profile turned off under Browser History is not read")
        remembering(history, home: home, plain: read)
    }

    /// The panel's reader remembers what it read, and reads again only the profiles their browsers have written to.
    static func remembering(_ history: BrowserHistory, home: URL, plain: HistoryTimelineRead) {
        let reader = HistoryTimelineReader(history: history)
        let same = { (read: HistoryTimelineRead?) in
            read?.timeline.merged == plain.timeline.merged && read?.timeline.byProfile == plain.timeline.byProfile
                && read?.timeline.profiles == plain.timeline.profiles && read?.failed == plain.failed && read?.read == plain.read
        }
        expect(reader.remembered(excluding: [], now: now, calendar: calendar) == nil, "Nothing is remembered before the first reading")
        let first = reader.read(excluding: [], now: now, calendar: calendar)
        expect(first.changed && same(first.read), "The first reading finds what a plain one does, and all of it is new")
        expect(same(reader.remembered(excluding: [], now: now, calendar: calendar)),
               "What was read is listed again without reading, the profile that could not be read named as before")
        let again = reader.read(excluding: [], now: now, calendar: calendar)
        expect(!again.changed && same(again.read), "Reading again with no file changed finds nothing new")

        // Whether a file was read again is told by spoiling it while leaving its date and size as they were.
        let file = home.appendingPathComponent("Library/Application Support/Firefox/Profiles/a1.default/places.sqlite")
        let original = try! Data(contentsOf: file)
        let date = Date(timeIntervalSince1970: 1_799_990_000)
        let stamp = { (date: Date) in try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path) }
        stamp(date)
        let touched = reader.read(excluding: [], now: now, calendar: calendar)
        expect(!touched.changed && same(touched.read), "A file its browser only touched is read again and changes nothing")
        try! Data(repeating: 0x58, count: original.count).write(to: file)
        stamp(date)
        let spoiled = reader.read(excluding: [], now: now, calendar: calendar)
        expect(!spoiled.changed && same(spoiled.read), "A profile whose file is as it was when read is not read again")
        try! original.write(to: file)
        database(file, ["INSERT INTO moz_places VALUES (9, 'https://new.example/', 'New', 0)",
                        "INSERT INTO moz_historyvisits VALUES (9, 9, \(BrowserHistory.firefoxTime(ago(0.5))), 1)"])
        stamp(date.addingTimeInterval(60))
        let newer = reader.read(excluding: [], now: now, calendar: calendar)
        expect(newer.changed && newer.read.timeline.byBrowser[.firefox]?.map(\.url) == ["https://new.example/", "https://fox.example/"]
               && newer.read.timeline.merged.count == plain.timeline.merged.count + 1 && newer.read.failed == plain.failed,
               "A profile its browser has written to is read again, and its new page is listed with the rest as remembered")
        expect(HistoryFileStamp(of: file) == HistoryFileStamp(of: file) && HistoryFileStamp(of: file).isKnown
               && !HistoryFileStamp(of: home.appendingPathComponent("nothing.sqlite")).isKnown,
               "A file is known by its date and size, and a missing file by neither")

        let window = HistoryStore.retention - 20 * 3_600
        let later = reader.remembered(excluding: [], now: now.addingTimeInterval(window), calendar: calendar)
        expect(later?.timeline.merged.contains { $0.time < ago(20) } == false && later?.timeline.merged.contains { $0.url == "https://new.example/" } == true,
               "Pages older than history is kept for are left out of what is remembered")
        var elsewhere = calendar
        elsewhere.timeZone = TimeZone(identifier: "America/New_York")!
        expect(reader.remembered(excluding: ["safari"], now: now, calendar: calendar) == nil && reader.remembered(excluding: [], now: now, calendar: elsewhere) == nil,
               "What was read of other profiles, or cut into days in another time zone, is not passed off as this reading")
        let fewer = reader.read(excluding: ["zen:a1.default"], now: now, calendar: calendar)
        expect(fewer.changed && fewer.read.timeline.browsers == [.safari, .chrome, .firefox]
               && reader.remembered(excluding: ["zen:a1.default"], now: now, calendar: calendar)?.timeline.browsers == [.safari, .chrome, .firefox],
               "A profile turned off is gone from the next reading and from what is remembered")
        let back = reader.read(excluding: [], now: now, calendar: calendar)
        expect(back.changed && back.read.timeline.byBrowser[.zen]?.map(\.url) == ["https://calm.example/"], "And turned on again it is read again")
        reader.forget()
        expect(reader.remembered(excluding: [], now: now, calendar: calendar) == nil, "Everything remembered can be let go")
    }

    /// A long history must list and search fast enough to follow typing.
    static func speed() {
        let began = DispatchTime.now().uptimeNanoseconds
        var folder = HistoryDayFolder(calendar: calendar)
        let sites = ["github.com", "docs.swift.org", "news.ycombinator.com", "developer.apple.com", "stackoverflow.com", "linear.app", "figma.com", "wikipedia.org"]
        for index in 0..<120_000 {
            folder.add(url: "https://\(sites[index % sites.count])/page/\(index)", title: "Project \(index % 977) engineering notes \(index)",
                       at: now.addingTimeInterval(Double(-index) * 130), browser: .safari, profile: "Safari")
        }
        let folded = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
        let started = DispatchTime.now().uptimeNanoseconds
        let timeline = HistoryTimeline([folder.entries])
        let built = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        var slowest = 0.0
        for query in ["", "engineering", "project 12 github", "swift notes 4", "nothing like this"] {
            let began = DispatchTime.now().uptimeNanoseconds
            let listing = timeline.listing(query: query)
            slowest = max(slowest, Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
            expect(query != "engineering" || listing.count == 120_000, "A broad search lists every page that matches")
        }
        let days = timeline.listing(query: "").days
        expect(timeline.merged.count == 120_000 && (181...182).contains(days.count) && days.map(\.count).reduce(0, +) == 120_000,
               "Half a year of pages is one list of days")
        print(String(format: "HistoryTimelineTests: 120,000 visits folded in %.0f ms, built in %.0f ms, slowest listing %.1f ms", folded, built, slowest))
        expect(slowest < 250, "Listing 120,000 pages takes \(slowest) ms, too long to follow typing")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        precondition(condition(), message)
    }
}
