import Foundation

@main
struct CommandTests {
    static var checks = 0

    static func main() {
        expect(PaletteCommand.query(in: " `gr ") == "gr", "A leading ` starts a command")
        expect(PaletteCommand.query(in: "`") == "" && PaletteCommand.query(in: "a`b") == nil && PaletteCommand.query(in: "?x") == nil,
               "Only a leading ` counts, even before a name is typed")
        expect(PaletteCommand.matches("", in: .chrome) == PaletteCommand.allCases, "Chrome lists every command")
        expect(PaletteCommand.matches("", in: .safari) == [.move, .copy, .dupes, .sweep, .undo, .history],
               "Safari lists the commands that need nothing only Chrome offers")
        expect(PaletteCommand.matches("group", in: .safari).isEmpty && PaletteCommand.matches("mu", in: .safari).isEmpty,
               "Safari never lists a command it cannot run")
        expect(PaletteCommand.matches("", in: .firefox) == [.move, .copy, .dupes, .sweep, .undo, .history, .mute]
               && PaletteCommand.matches("", in: .zen) == PaletteCommand.allCases,
               "Firefox also mutes, through the extension it is reached by; Zen groups too, into its folders")
        expect(PaletteCommand.matches("folders", in: .zen) == [.group, .ungroup] && PaletteCommand.matches("folders", in: .chrome).isEmpty
               && PaletteCommand.matches("topic", in: .zen) == [.group],
               "In Zen the commands describe themselves by its folders")
        expect(PaletteCommand.choices("group", context: CommandContext(browser: .zen)).first?.detail == "Sort this space's loose tabs into folders by topic"
               && PaletteCommand.choices("ungroup", context: CommandContext(browser: .zen)).map(\.detail) == ["Unpack the folders `group made; their tabs are loose again"]
               && PaletteCommand.choices("group", context: CommandContext(browser: .chrome)).first?.detail == PaletteCommand.group.summary,
               "Their rows say what they do in the browser the palette is over")
        expect(PaletteCommand.matches("GR", in: .chrome) == [.group, .ungroup] && PaletteCommand.matches("sw", in: .chrome) == [.sweep],
               "Names match from their start, ignoring case, before summaries that mention the text")
        expect(PaletteCommand.matches("topic", in: .chrome) == [.group], "Summaries match too")
        expect(PaletteCommand.matches("roup", in: .chrome) == [.group, .ungroup] && PaletteCommand.matches("zebra", in: .chrome).isEmpty,
               "Text inside a name is found through the summary, and unrelated text finds nothing")
        expect(PaletteCommand.matches("m", in: .chrome) == [.move, .mute] && PaletteCommand.matches("move work", in: .chrome) == [.move],
               "Only the first word names the command")
        expect(PaletteCommand.allCases.allSatisfy { !$0.summary.isEmpty && !$0.browsers.isEmpty && !$0.symbol.isEmpty },
               "Every command describes itself, has its own symbol and works somewhere")
        expect(Set(PaletteCommand.allCases.map(\.symbol)).count == PaletteCommand.allCases.count, "No two commands share a symbol")

        var context = CommandContext(browser: .safari)
        expect(PaletteCommand.choices("move", context: context).map(\.option) == [nil],
               "With nowhere to go, move still lists one row, which says so")
        context.places = [CommandPlace(id: "chrome:Profile 3", name: "Work"), CommandPlace(id: "chrome:Default", name: "Personal")]
        let moves = PaletteCommand.choices("m", context: context)
        expect(moves.map(\.option) == ["chrome:Profile 3", "chrome:Default"] && moves[0].title == "move to Work",
               "Move lists a row per other place, the next place first, so `m and Enter moves there")
        expect(PaletteCommand.choices("move pers", context: context).map(\.option) == ["chrome:Default"]
               && PaletteCommand.choices("move to WORK", context: context).map(\.option) == ["chrome:Profile 3"]
               && PaletteCommand.choices("move to", context: context).count == 2
               && PaletteCommand.choices("move nowhere", context: context).isEmpty, "Text after move picks the place by name")

        expect(PaletteCommand.choices("copy", context: context).map(\.option) == ["address", "markdown"]
               && PaletteCommand.choices("copy md", context: context).map(\.option) == ["markdown"]
               && PaletteCommand.choices("copy link", context: context).map(\.title) == ["copy link"]
               && PaletteCommand.choices("copy u", context: context).map(\.option) == ["address"], "Copy offers the address or a Markdown link")
        expect(PaletteCommand.choices("address", context: context).map(\.option) == ["address", "markdown"],
               "A command found through its summary lists all its rows")

        expect(PaletteCommand.choices("dupes", context: context)[0].detail == "No page is open twice here", "Nothing to close is said plainly")
        context.duplicates = 1
        expect(PaletteCommand.choices("du", context: context)[0].detail.contains("1 duplicate tab "), "One duplicate is counted in the singular")
        context.stale = { hours in hours >= 14 * 24 ? 3 : 12 }
        let sweep = PaletteCommand.choices("sweep", context: context)[0]
        expect(sweep.option == "168" && sweep.title == "sweep" && sweep.detail == "Close 12 tabs not viewed for 1 week; Enter shows them first",
               "Sweep allows a week until another time is swept with, and Enter shows the tabs before closing them")
        context.sweepHours = 336
        expect(PaletteCommand.choices("sweep", context: context)[0].option == "336"
               && PaletteCommand.choices("sweep", context: context)[0].detail.hasPrefix("Close 3 tabs not viewed for 2 weeks"),
               "Sweep starts from the time it last swept with")
        context.sweepHours = SweepAge.standard
        let longer = PaletteCommand.choices("sweep 14", context: context)[0]
        expect(longer.option == "336" && longer.title == "sweep 14" && longer.detail.hasPrefix("Close 3 tabs not viewed for 2 weeks"),
               "A number after sweep is its days")
        expect(PaletteCommand.choices("sweep 12h", context: context)[0].option == "12"
               && PaletteCommand.choices("sweep 3 mo", context: context)[0].option == "2160", "Other units can be typed after it")
        expect(PaletteCommand.choices("sweep soon", context: context)[0].option == "168"
               && PaletteCommand.choices("sweep 9000", context: context)[0].option == "8760", "The time stays sensible whatever is typed")
        expect(PaletteCommand.choices("sweep all", context: context)[0].option == "0"
               && PaletteCommand.choices("sweep 0", context: context)[0].option == "0"
               && PaletteCommand.choices("sweep all", context: context)[0].detail == "Close 12 tabs; Enter shows them first",
               "All, or no time at all, sweeps everything, and the row needs no time to explain it")
        context.stale = { _ in 0 }
        expect(PaletteCommand.choices("sweep", context: context)[0].detail == "No tab here went unviewed for 1 week; Enter picks another time"
               && PaletteCommand.choices("sweep all", context: context)[0].detail == "No other tab here; Enter picks another time",
               "With nothing to close, the row says Enter can pick another time")

        expect(SweepAge.stops == SweepAge.stops.sorted() && SweepAge.stops.first == SweepAge.range.lowerBound
               && SweepAge.stops.last == SweepAge.range.upperBound && SweepAge.labeled.allSatisfy(SweepAge.stops.contains),
               "The dial's stops run in order from an hour to a year, and every named one is a stop")
        expect(SweepAge.position(0) == 0 && SweepAge.position(-3) == 0 && abs(SweepAge.position(8760) - 1) < 1e-9
               && SweepAge.position(99_999) == 1 && SweepAge.position(24) < SweepAge.position(168),
               "The dial runs from everything to a year, and stays on it")
        expect(SweepAge.position(0.5) > 0 && SweepAge.position(0.5) < SweepAge.position(1) && SweepAge.position(1) < SweepAge.position(2),
               "Ages under an hour lie between everything and an hour, so the scale never folds back")
        expect(SweepAge.stops.allSatisfy { SweepAge.stop(at: SweepAge.position(Double($0))) == $0 }
               && SweepAge.stop(at: SweepAge.position(150)) == 168, "A place on the dial snaps to the nearest stop")
        expect(SweepAge.step(168, by: 1) == 240 && SweepAge.step(168, by: -2) == 96 && SweepAge.step(1, by: -1) == SweepAge.everything
               && SweepAge.step(SweepAge.everything, by: -1) == SweepAge.everything && SweepAge.step(8760, by: 3) == 8760,
               "Steps go stop by stop, from everything up, and stop at the ends")
        expect(SweepAge.step(200, by: 1) == 240 && SweepAge.step(200, by: -1) == 168, "A typed time between stops steps to the stop beside it")
        expect(SweepAge.parse("14") == 336 && SweepAge.parse("2w") == 336 && SweepAge.parse("36 hours") == 36 && SweepAge.parse("1y") == 8760
               && SweepAge.parse("All") == 0 && SweepAge.parse("everything") == 0
               && SweepAge.parse("") == nil && SweepAge.parse("soon") == nil && SweepAge.parse("3 lightyears") == nil,
               "Typed times read days by default and the usual units")
        expect(SweepAge.describe(0) == "everything" && SweepAge.reason(0).isEmpty && SweepAge.reason(24) == " not viewed for 1 day"
               && SweepAge.describe(1) == "1 hour" && SweepAge.describe(36) == "36 hours" && SweepAge.describe(24) == "1 day"
               && SweepAge.describe(240) == "10 days" && SweepAge.describe(336) == "2 weeks" && SweepAge.describe(720) == "1 month"
               && SweepAge.describe(2160) == "3 months" && SweepAge.describe(8760) == "1 year" && SweepAge.describe(35 * 24) == "35 days",
               "Times are written in their natural unit")
        expect(SweepAge.labeled.map(SweepAge.short) == ["all", "1h", "8h", "1d", "1w", "1mo", "3mo", "1y"], "The dial names its marks briefly")
        expect(SweepAge.ago(20) == "1m" && SweepAge.ago(5 * 3600) == "5h" && SweepAge.ago(3 * 86_400) == "3d" && SweepAge.ago(20 * 86_400) == "2w"
               && SweepAge.ago(100 * 86_400) == "3mo" && SweepAge.ago(400 * 86_400) == "1y", "Ages are short and whole")
        expect(PaletteCommand.choices("undo", context: context)[0].detail == "Nothing to reopen", "Undo says when there is nothing to reopen")
        context.undoable = 4
        expect(PaletteCommand.choices("undo", context: context)[0].detail == "Reopen 4 tabs Tab Scout closed", "Undo counts what it reopens")
        expect(PaletteCommand.choices("", context: context).count == 8 && PaletteCommand.choices("", context: context).allSatisfy { !$0.detail.isEmpty },
               "With nothing typed every row of every command is listed and explained")

        expect(PaletteCommand.matches("h", in: .safari).first == .history && PaletteCommand.matches("hist", in: .zen) == [.history]
               && PaletteCommand.matches("day by day", in: .chrome) == [.history], "History is offered over every browser, first for its letter")
        let history = PaletteCommand.choices("history", context: context)
        expect(history.count == 1 && history[0].option == nil && history[0].title == "history"
               && history[0].detail == "Search every browser's history, day by day", "History is one row, which opens every browser's history")
        let looked = PaletteCommand.choices("hi  Swift Forums ", context: context)
        expect(looked.count == 1 && looked[0].option == "Swift Forums" && looked[0].title == "history Swift Forums"
               && looked[0].detail == "Search every browser's history for \u{201C}Swift Forums\u{201D}",
               "Words after it are what it looks for, kept as they were typed")
        context.historyOn = false
        expect(PaletteCommand.choices("history swift", context: context).map(\.option) == [nil]
               && PaletteCommand.choices("history", context: context)[0].detail == "Browser history is off; Enter opens Settings to turn it on",
               "With browser history off the row says where to turn it on, and looks for nothing")
        context.historyOn = true
        context.browser = .chrome
        expect(PaletteCommand.choices("mute", context: context).map(\.command) == [.mute], "Chrome's own commands are single rows")

        expect(PaletteCommand.markdownLink(title: "Fix [ACT-1] (draft)", url: "https://example.org/a(b) c")
               == "[Fix \\[ACT-1\\] (draft)](https://example.org/a%28b%29%20c)", "A Markdown link survives brackets, parentheses and spaces")
        expect(PaletteCommand.markdownLink(title: "", url: "https://example.org/") == "[https://example.org/](https://example.org/)"
               && PaletteCommand.markdownLink(title: "Two\nlines", url: "https://e.org/") == "[Two lines](https://e.org/)",
               "A missing title falls back on the address, and a title stays on one line")
        expect(PaletteCommand.counted(1, "tab") == "1 tab" && PaletteCommand.counted(0, "tab") == "0 tabs", "Counts read naturally")
        print("Passed \(checks) command checks")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { fatalError(message) }
    }
}
