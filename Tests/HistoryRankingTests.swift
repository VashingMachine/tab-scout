import Foundation

@main
struct HistoryRankingTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static var checks = 0

    static func main() {
        relevance()
        tabRanking()
        historyRanking()
        resultComposition()
        previousTab()
        recentlyViewed()
        learnedChoices()
        enterDefault()
        currentTab()
        queryIdentity()
        navigation()
        clickActivation()
        selectionRetention()
        ownPages()
        print("Passed \(checks) history ranking and result navigation checks")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        // fatalError prints the message in optimized builds too.
        if !condition() { fatalError(message) }
    }

    static func date(daysAgo: Double) -> Date { now.addingTimeInterval(-daysAgo * 86_400) }

    static func tab(_ title: String, _ url: String, window: Int = 1, index: Int = 1) -> BrowserTab {
        BrowserTab(windowID: window, index: index, title: title, url: url)
    }

    static func visit(_ title: String, _ url: String, days: Double = 0, count: Int = 1) -> HistoryVisit {
        HistoryVisit(url: url, title: title, lastVisited: date(daysAgo: days), visitCount: count)
    }

    static func search(_ query: String, days: Double = 0, count: Int = 1) -> PastSearch {
        PastSearch(query: query, lastUsed: date(daysAgo: days), useCount: count)
    }

    static func rows(_ query: String, tabs: [BrowserTab] = [], visits: [HistoryVisit] = [],
                     searches: [PastSearch] = [], suggestions: [String] = [], previous: BrowserTab? = nil,
                     active: BrowserTab? = nil, context: RankingContext = RankingContext(),
                     browser: Browser = .safari) -> [SearchRow] {
        SearchResultBuilder.rows(query: query, matches: TabSearchIndex(tabs).matches(query: query),
                                 allTabs: tabs,
                                 history: HistorySearchIndex(HistorySnapshot(visits: visits, searches: searches)),
                                 suggestions: suggestions, now: now, previousTab: previous, activeTab: active,
                                 context: context, browser: browser)
    }

    /// Typed text that is an address of the browser's own pages, such as "about:" in Zen.
    static func ownPages() {
        let page = { (name: String) in SearchRow.page(Browser.zen.pages.first { $0.url == "about:" + name }!) }
        let zen = { (title: String, url: String, index: Int) in BrowserTab(browser: .zen, windowID: 1, index: index, title: title, url: url) }
        let docs = zen("About config files", "https://docs.example/about-config", 1)
        let searched = [search("about:config"), search("about:blank")]
        let all = rows("about:", tabs: [docs], searches: searched, suggestions: ["about: blank"], browser: .zen)
        expect(all == Browser.zen.pages.map(SearchRow.page) + [.newTab(.url("about:")), .tab(docs)] && all.first == page("config"),
               "\"about:\" lists every page of the browser, then the typed text as an address, then matching tabs")
        expect(rows("about:config", tabs: [docs], searches: searched, suggestions: ["about:config firefox"], browser: .zen)
               == [page("config"), page("buildconfig")],
               "A page's whole address lists it first with no row for the typed text, and no earlier search or suggestion")
        expect(rows("about:conf", browser: .zen) == [page("config"), page("buildconfig"), .newTab(.url("about:conf"))]
               && rows("about:blank", browser: .zen) == [.newTab(.url("about:blank"))],
               "Unfinished text and a page the browser does not list are offered as typed, after the pages found")
        expect(rows("about:preferences#privacy", browser: .zen) == [.newTab(.url("about:preferences#privacy")), page("preferences")],
               "Text naming a part of a page comes before the page itself")
        let open = zen("Advanced Preferences", "about:config", 2)
        let settings = zen("Settings", "about:preferences#general", 3)
        expect(rows("about:config", tabs: [docs, open, settings], browser: .zen) == [.tab(open), page("buildconfig")],
               "A page already open in a tab is listed as that tab, once")
        expect(Array(rows("about:", tabs: [open, settings], browser: .zen).prefix(3)) == [.tab(open), .tab(settings), page("addons")]
               && Array(rows("about:", tabs: [open, settings], active: open, browser: .zen).prefix(2)) == [page("config"), .tab(settings)],
               "Open pages keep their place among the pages, and the tab on screen is not one to switch to")
        let elsewhere = BrowserTab(browser: .safari, windowID: 1, index: 4, title: "Blank", url: "about:config")
        expect(rows("about:config", tabs: [elsewhere], browser: .zen).first == page("config"), "Another browser's tab does not stand in for the page")
        expect(rows("about:config", tabs: [docs], searches: searched, suggestions: ["about:config firefox"], browser: .chrome)
               == rows("about:config", tabs: [docs], searches: searched, suggestions: ["about:config firefox"])
               && rows("about:config", searches: searched).contains(.newTab(.search("about:config")))
               && rows("about:config", searches: searched).contains(.recentSearch(searched[0])),
               "In Chrome and Safari the same text stays a search, with its earlier searches")
        expect(page("config").destination == .url("about:config") && page("config").isSelectable
               && SearchRow.retainedSelection(of: page("config"), in: [page("preferences"), page("config")]) == 1,
               "A page row opens its address and keeps the selection when the list changes")
    }

    static func displayedTabs(_ rows: [SearchRow]) -> [BrowserTab] {
        rows.compactMap { if case .tab(let item) = $0 { return item }; return nil }
    }

    static func remoteQueries(_ rows: [SearchRow]) -> [String] {
        rows.compactMap { if case .suggestion(let query) = $0 { return query }; return nil }
    }

    static func relevance() {
        let fresh = HistoryRelevance.score(lastUsed: now, count: 1, now: now)
        let monthOld = HistoryRelevance.score(lastUsed: date(daysAgo: 30), count: 1, now: now)
        let yearOld = HistoryRelevance.score(lastUsed: date(daysAgo: 365), count: 1, now: now)
        expect(fresh > monthOld && monthOld > yearOld, "Recency decays monotonically over time")
        expect(HistoryRelevance.score(lastUsed: now, count: 10, now: now) > fresh,
               "Repeated successful choices receive a frequency boost")
        expect(HistoryRelevance.score(lastUsed: now, count: 100_000, now: now) <= 60,
               "Very high frequency is capped rather than dominating relevance")
        expect(fresh > HistoryRelevance.score(lastUsed: date(daysAgo: 180), count: 100_000, now: now),
               "A new infrequent choice outranks a very old frequent choice at equal match quality")
        expect(HistoryRelevance.score(lastUsed: date(daysAgo: -5), count: 1, now: now) == fresh,
               "Future timestamps cannot gain extra recency")
        expect(HistoryRelevance.score(lastUsed: now, count: -1, now: now).isFinite,
               "Invalid negative counts cannot produce NaN or infinity")
        expect(HistoryRelevance.score(lastUsed: now, count: -1, now: now)
               == HistoryRelevance.score(lastUsed: now, count: 0, now: now),
               "Negative counts are treated as zero")
        expect(HistoryRelevance.score(lastUsed: now, count: 1_000, now: now)
               == HistoryRelevance.score(lastUsed: now, count: 1_000_000, now: now),
               "Frequency remains bounded after saturation")
    }

    static func tabRanking() {
        let exact = tab("work", "https://example.com/exact")
        let prefix = tab("work notes", "https://example.com/prefix", index: 2)
        let token = tab("notes about work", "https://example.com/token", index: 3)
        let inventory = [token, prefix, exact]
        let index = HistorySearchIndex(HistorySnapshot(visits: [
            visit(prefix.title, prefix.url, count: 100_000),
            visit(token.title, token.url, count: 100_000)
        ], searches: []))
        expect(index.rankTabs(TabSearchIndex(inventory).matches(query: "work"), now: now)
               == [exact, prefix, token], "Tab match tiers dominate history frequency and recency")

        let old = tab("work alpha", "https://example.com/old")
        let recent = tab("work beta", "https://example.com/recent", index: 2)
        let recentIndex = HistorySearchIndex(HistorySnapshot(visits: [
            visit(old.title, old.url, days: 30), visit(recent.title, recent.url)
        ], searches: []))
        expect(recentIndex.rankTabs(TabSearchIndex([old, recent]).matches(query: "work"), now: now)
               == [recent, old], "Recent history boosts equal-quality open tabs")
        let frequentIndex = HistorySearchIndex(HistorySnapshot(visits: [
            visit(old.title, old.url, count: 1), visit(recent.title, recent.url, count: 10)
        ], searches: []))
        expect(frequentIndex.rankTabs(TabSearchIndex([old, recent]).matches(query: "work"), now: now)
               == [recent, old], "Frequent history boosts equally recent matching tabs")

        let decayed = HistorySearchIndex(HistorySnapshot(visits: [
            visit(old.title, old.url, days: 180, count: 100_000), visit(recent.title, recent.url)
        ], searches: []))
        expect(decayed.rankTabs(TabSearchIndex([old, recent]).matches(query: "work"), now: now)
               == [recent, old], "Old frequency cannot permanently win an equal-quality tab match")
        expect(HistorySearchIndex(.empty).rankTabs(TabSearchIndex([old, recent]).matches(query: "work"), now: now)
               == [old, recent], "Without history equal-quality tabs preserve inventory order")

        let canonical = tab("work canonical", "https://EXAMPLE.com:443/", index: 4)
        let canonicalIndex = HistorySearchIndex(HistorySnapshot(visits: [
            visit("Previous title", "https://example.com", count: 20)
        ], searches: []))
        expect(canonicalIndex.rankTabs(TabSearchIndex([old, canonical]).matches(query: "work"), now: now)
               .first == canonical, "Usage follows normalized URLs despite a changed title or default port")

        let sameURL = tab("work recent title", recent.url, index: 5)
        expect(recentIndex.rankTabs(TabSearchIndex([sameURL, recent]).matches(query: "work"), now: now)
               == [sameURL, recent], "Duplicate open destinations preserve deterministic inventory order")
        expect(index.rankTabs([], now: now).isEmpty, "Empty matching tabs produce no results")
    }

    static func historyRanking() {
        let exact = visit("work", "https://example.com/exact", days: 180)
        let prefix = visit("work notes", "https://example.com/prefix", count: 100_000)
        let token = visit("notes about work", "https://example.com/token", count: 100_000)
        let history = HistorySearchIndex(HistorySnapshot(visits: [token, prefix, exact], searches: [
            search("notes about work", count: 100_000), search("work tools", count: 100_000),
            search("work", days: 180)
        ]))
        expect(history.browsingMatches(query: "work", now: now) == [exact, prefix, token],
               "History title match quality outranks large frequency and recency differences")
        expect(history.recentSearches(query: "work", now: now).map(\.query)
               == ["work", "work tools", "notes about work"],
               "Recent query exact, prefix and token tiers are ranked before usage")

        let host = visit("Unrelated title", "https://work/path", days: 180)
        let title = visit("work", "https://example.com/path", count: 100_000)
        expect(HistorySearchIndex(HistorySnapshot(visits: [title, host], searches: []))
               .browsingMatches(query: "work", now: now).first == host,
               "Exact host matches retain priority over an exact title boosted by history")

        let old = visit("work alpha", "https://example.com/a", days: 30)
        let fresh = visit("work beta", "https://example.com/b")
        expect(HistorySearchIndex(HistorySnapshot(visits: [old, fresh], searches: []))
               .browsingMatches(query: "work", now: now) == [fresh, old],
               "Equal-quality history visits are recency ranked")
        expect(HistorySearchIndex(HistorySnapshot(visits: [], searches: [
            search("work alpha"), search("work beta", count: 10)
        ])).recentSearches(query: "work", now: now).map(\.query) == ["work beta", "work alpha"],
               "Equal-quality recent queries use frequency to break a recency tie")

        expect(history.browsingMatches(query: "", now: now).isEmpty,
               "Empty input does not expose unrelated browsing history")
        expect(history.browsingMatches(query: "work missing", now: now).isEmpty,
               "Every query token is required for a history match")
        expect(history.recentSearches(query: "work missing", now: now).isEmpty,
               "Every query token is required for a recent search match")

        let tied = HistorySearchIndex(HistorySnapshot(visits: [
            visit("work b", "https://example.com/b"), visit("work a", "https://example.com/a")
        ], searches: [search("work b"), search("work a")]))
        expect(tied.browsingMatches(query: "work", now: now).map(\.title) == ["work b", "work a"],
               "History visit ties preserve source order")
        expect(tied.recentSearches(query: "work", now: now).map(\.query) == ["work b", "work a"],
               "Recent search ties preserve source order")

        let googleVisit = visit("work - Google Search", "https://www.google.com/search?client=safari&q=work")
        expect(HistorySearchIndex(HistorySnapshot(visits: [googleVisit], searches: [search("work")]))
               .browsingMatches(query: "work", now: now).isEmpty,
               "Known Google result pages are presented as queries instead of duplicate website history")

        let many = HistorySearchIndex(HistorySnapshot(visits: (0..<20).map {
            visit("work \($0)", "https://example.com/\($0)")
        }, searches: (0..<20).map { search("work \($0)", days: Double($0)) }))
        expect(many.browsingMatches(query: "work", now: now).count == 8, "Browsing history is bounded")
        expect(many.recentSearches(query: "work", now: now).count == 5, "Matching recent searches are bounded")
        expect(many.recentSearches(query: "", now: now).map(\.query) == (0..<5).map { "work \($0)" },
               "Empty-input recent searches use most recent first without frequency promotion")
    }

    static func resultComposition() {
        let provider = ["chat games", "chat meaning", "chat rooms"]
        let plain = rows("chat", suggestions: provider)
        expect(remoteQueries(plain) == provider, "Without local history provider ordering is unchanged")
        expect(plain.first == .newTab(.search("chat")), "Raw query is the default when no local matches exist")
        expect(plain.contains(.section(.google)), "Remote predictions have a Google section")

        let duplicateTyped = rows("coffee  beans", suggestions: ["Coffee beans", "coffee  beans", "coffee beans origin"])
        expect(remoteQueries(duplicateTyped) == ["coffee beans origin"],
               "Predictions equal to the normalized typed query are omitted")
        expect(duplicateTyped.first == .newTab(.search("coffee  beans")),
               "Omitting an exact Google prediction leaves the original raw-query action as default")
        let blank = rows(" \n\t ", searches: [search("recent search")], suggestions: provider)
        expect(blank.first == .newTab(.defaultPage), "Whitespace-only input defaults to Safari's configured new-tab page")
        expect(rows("") == [.newTab(.defaultPage)], "Empty input without local results offers only the native new-tab action")
        expect(remoteQueries(blank).isEmpty && !blank.contains(.section(.google)),
               "Empty input never displays remote predictions")
        expect(blank.contains(.section(.recent)), "Recent searches remain available below empty-input default")
        let emptyWithTabs = rows("", tabs: [tab("Open page", "https://example.com")],
                                 searches: [search("recent search")])
        expect(emptyWithTabs == [.tab(tab("Open page", "https://example.com")), .newTab(.defaultPage),
                                 .section(.recent), .recentSearch(search("recent search"))],
               "Empty input lists open tabs, then the new-tab action, then recent searches")
        expect(ResultNavigation.first(in: emptyWithTabs) == 0, "Enter initially targets the first open tab for empty input")
        expect(rows(" example.com/docs ").first == .newTab(.url("https://example.com/docs")),
               "Nonempty URL creation is unchanged by the native new-tab default")

        let current = tab("New title", "https://EXAMPLE.com:443/", index: 7)
        let oldTitle = visit("Swift documentation", "https://example.com")
        let reused = rows("swift", tabs: [current], visits: [oldTitle])
        expect(TabSearchIndex([current]).matches(query: "swift").isEmpty,
               "Fixture's current tab title and URL do not independently match")
        expect(displayedTabs(reused) == [current],
               "A matching previous history title reuses its currently open tab")
        expect(!reused.contains(.history(oldTitle)), "Reusing an open destination cannot create a duplicate history action")
        expect(reused.first(where: \.isSelectable) == .tab(current),
               "An open tab recovered through history remains the default local destination")
        expect(SearchRow.tab(current).destination == nil, "Recovered tabs use switching, not URL creation")
        let lookup = OpenTabLookup([current])
        expect(lookup.tab(for: HistoryIdentity.url(oldTitle.url)!) == current,
               "Cached open-tab lookup uses the same normalized destination identity")
        let cachedRows = SearchResultBuilder.rows(query: "swift", matches: [], allTabs: [current],
                                                  history: HistorySearchIndex(HistorySnapshot(visits: [oldTitle], searches: [])),
                                                  suggestions: [], now: now, openTabs: lookup)
        expect(cachedRows == reused, "Cached lookup preserves default-builder results exactly")

        let first = tab("Swift reference", "https://example.com/reference")
        let second = tab("Swift reference", first.url, window: 2, index: 4)
        let duplicated = rows("swift", tabs: [first, second], visits: [
            visit("Swift reference", first.url), visit("Swift reference duplicate", first.url)
        ])
        expect(displayedTabs(duplicated) == [first, second], "Separate open tabs remain distinct even at the same URL")
        expect(!duplicated.contains(.section(.history)), "Already matched open destinations suppress all redundant history rows")
        expect(OpenTabLookup([first, second]).tab(for: HistoryIdentity.url(first.url)!) == first,
               "Cached lookup chooses the first snapshot tab deterministically for a repeated URL")

        let duplicateHistory = rows("swift", visits: [
            visit("Swift docs", "https://example.com"), visit("Swift docs copy", "https://EXAMPLE.com:443/")
        ])
        expect(duplicateHistory.filter { if case .history = $0 { return true }; return false }.count == 1,
               "Equivalent browsing history destinations are displayed only once")
        expect(rows("swift", visits: [oldTitle]).contains(.history(oldTitle)),
               "A closed historical destination opens through a history row")
        expect(SearchRow.history(oldTitle).destination == .url(oldTitle.url), "History rows resolve to their visited URL")
        let sections = rows("swift", visits: [oldTitle], searches: [search("swift docs")], suggestions: ["swift tools"])
        expect(sections == [.section(.history), .history(oldTitle), .section(.recent), .recentSearch(search("swift docs")),
                            .newTab(.search("swift")), .section(.google), .suggestion("swift tools")],
               "Visited pages are listed above earlier searches, then the typed text and Google's suggestions")
        expect(ResultNavigation.first(in: sections) == 1, "Enter initially opens the best visited page, not an earlier search")
        expect(SearchRow.recentSearch(search("swift docs")).destination == .search("swift docs"),
               "Recent search rows execute the saved query")
        expect(SearchRow.suggestion("swift tools").destination == .search("swift tools"),
               "Remote prediction rows execute their displayed query")

        let manyTabs = (0..<30).map { tab("work \($0)", "https://example.com/\($0)", index: $0 + 1) }
        expect(displayedTabs(rows("work", tabs: manyTabs)) == manyTabs, "Every matching open tab remains reachable")
        expect(displayedTabs(rows("", tabs: manyTabs)) == manyTabs, "Empty input keeps the complete open-tab inventory")
        expect(remoteQueries(rows("work", suggestions: (0..<20).map { "work \($0)" })).count == 8,
               "Google predictions are bounded")
        expect(rows("swift", suggestions: []).allSatisfy(\.isSelectable), "No empty section headers are emitted")
        let invalidVisit = visit("work invalid", "file:///private/synthetic-history")
        let invalidRows = rows("work", tabs: [tab("Unrelated", "about:blank")], visits: [invalidVisit])
        expect(!invalidRows.contains(.section(.history)), "Invalid history URLs cannot emit a history section")
        expect(displayedTabs(invalidRows).isEmpty,
               "Two nil URL identities cannot accidentally recover an unrelated open tab")
        expect(!invalidRows.contains(.history(invalidVisit)), "Invalid history destinations cannot become selectable rows")
        expect(OpenTabLookup([tab("Invalid", invalidVisit.url)]).tab(for: invalidVisit.url) == nil,
               "Cached lookup excludes invalid URL identities entirely")
    }

    static func queryIdentity() {
        let googleA = "https://www.google.com/search?client=safari&q=%C5%81%C3%B3d%C5%BA+Trips"
        let googleB = "https://www.google.pl/search?q=lodz%20trips&client=safari"
        let first = HistorySearchQuery.from(url: googleA)
        let second = HistorySearchQuery.from(url: googleB)
        expect(first == "Łódź Trips", "Google history query extraction decodes form spaces and Unicode")
        expect(second == "lodz trips", "Google query extraction ignores unrelated client parameters")
        expect(HistoryIdentity.query(first!) == HistoryIdentity.query(second!),
               "Queries normalize case and Polish diacritics across search URLs")
        let merged = HistoryStore.merge(HistorySnapshot(visits: [], searches: [search(first!, days: 2)]),
                                        HistorySnapshot(visits: [], searches: [search(second!, count: 3)]), now: now)
        expect(merged.searches.count == 1 && merged.searches[0].useCount == 3,
               "Equivalent Google search history merges without inflating duplicate counts")
        let combined = rows("lodz", searches: merged.searches,
                            suggestions: ["ŁÓDŹ trips", "lodz trips", "Łódź Train", "LODZ TRAIN", "lodz weather"])
        expect(remoteQueries(combined) == ["Łódź Train", "lodz weather"],
               "Recent Google queries suppress equivalent predictions and remote duplicates")
        expect(combined.filter { if case .recentSearch = $0 { return true }; return false }.count == 1,
               "Merged recent queries display a single local row")

        for invalid in ["https://google.com.evil.example/search?q=work",
                        "https://evilgoogle.com/search?q=work", "https://maps.google.com/search?q=work",
                        "https://www.google.com/url?q=work", "https://www.google.com/search?q=",
                        "https://www.google.com/search?q=work&q=other", "file:///search?q=work"] {
            expect(HistorySearchQuery.from(url: invalid) == nil,
                   "Untrusted or ambiguous Google history query rejected: \(invalid)")
        }
    }

    static func previousTab() {
        let current = tab("Current", "https://example.com/current")
        let previous = tab("Previous", "https://example.com/previous", index: 2)
        let other = tab("Other", "https://example.com/other", window: 2)
        let inventory = [current, previous, other]
        let empty = rows("", tabs: inventory, searches: [search("recent search")], previous: previous, active: current)
        expect(empty == [.previousTab(previous), .tab(other), .newTab(.defaultPage), .section(.recent), .recentSearch(search("recent search"))],
               "Empty input lists the previous tab, the other open tabs, then the new-tab action, without a tab header")
        expect(ResultNavigation.first(in: empty) == 0, "Enter initially returns to the previous tab")
        expect(SearchRow.previousTab(previous).isSelectable && SearchRow.previousTab(previous).destination == nil,
               "The previous tab switches tabs rather than opening a URL")
        expect(rows(" \n ", tabs: inventory, previous: previous, active: current).first == .previousTab(previous),
               "Whitespace-only input still offers the previous tab")
        let typed = rows("example", tabs: inventory, previous: previous, active: current)
        expect(!typed.contains(.previousTab(previous)) && displayedTabs(typed) == [previous, other],
               "Typing replaces the previous-tab shortcut with ordinary ranked results")
        expect(rows("", tabs: inventory).first == .tab(current) && rows("", tabs: inventory).last == .newTab(.defaultPage),
               "Without a previous tab the open tabs still come first and the new-tab action last")
        expect(rows("", tabs: [current], searches: [search("recent search")], active: current).first == .newTab(.defaultPage),
               "With only the current tab open, Enter opens a new tab")
    }

    static func recentlyViewed() {
        let current = tab("Current", "https://example.com/current")
        let a = tab("Alpha notes", "https://example.com/a", index: 2)
        let b = tab("Beta notes", "https://example.com/b", index: 3)
        let c = tab("Gamma notes", "https://example.com/c", index: 4)
        let d = tab("Delta notes", "https://example.com/d", index: 5)
        let inventory = [current, a, b, c, d]
        let viewed = RankingContext(focusOrder: [current, c, a, d])
        let empty = rows("", tabs: inventory, previous: c, active: current, context: viewed)
        expect(empty.prefix(4) == [.previousTab(c), .tab(a), .tab(d), .tab(b)],
               "Empty input lists the other tabs most recently viewed first, never-viewed tabs last")
        expect(displayedTabs(rows("", tabs: inventory, visits: [visit(b.title, b.url, count: 100_000)],
                                  previous: c, active: current, context: viewed)).first == a,
               "Having just viewed a tab outweighs heavy history for empty input")
        expect(displayedTabs(rows("notes", tabs: inventory, active: current, context: viewed)) == [c, a, d, b],
               "Among equally good matches the most recently viewed comes first")
        let exact = tab("notes", "https://example.com/exact", index: 6)
        expect(displayedTabs(rows("notes", tabs: inventory + [exact], active: current, context: viewed)).first == exact,
               "Recency cannot lift a weaker match over a much better one")
        expect(TabRanker.recency(rank: 0) == 1 && TabRanker.recency(rank: 1) < 1 && TabRanker.recency(rank: 40) < 0.001,
               "Recency fades with every tab switch")
        let read = RankingContext(focusOrder: [current, c], dwell: [b: 0.9, d: 0.3])
        expect(displayedTabs(rows("", tabs: inventory, previous: c, active: current, context: read)) == [b, d, a],
               "Without recent views, the tabs read longest come first")
        expect(displayedTabs(rows("", tabs: inventory, previous: a, active: current, context: RankingContext(focusOrder: [current, a, c], dwell: [b: 1])))
               .first == c, "A recent view still outweighs long reading")

        let ticket = tab("[ACME-1] Login - Jira", "https://acme.atlassian.net/browse/ACME-1", index: 7)
        let pull = tab("ACME-1: fix login · Pull Request #4", "https://github.com/acme/api/pull/4", index: 8)
        let working = [pull, a, b, c, d, ticket]
        let related = RankingContext(focusOrder: [pull, c, a, d],
                                     related: RelatedTabs.relations(to: pull, in: working).mapValues(\.strength))
        expect(displayedTabs(rows("", tabs: working, previous: c, active: pull, context: related)).prefix(2) == [ticket, a],
               "A tab about the same work as the page on screen follows the previous tab")
        expect(displayedTabs(rows("notes", tabs: working, active: pull, context: related)) == [c, a, d, b],
               "Relations never add tabs that do not match the typed text")

        let habitual = RankingContext(focusOrder: [current, c], transition: [d: 0.9], timeOfDay: [b: 0.3])
        expect(displayedTabs(rows("", tabs: inventory, previous: c, active: current, context: habitual)) == [d, b, a],
               "Without recent views, the site that usually comes next leads, then the site of this hour")
        expect(displayedTabs(rows("notes", tabs: inventory, active: current, context: RankingContext(transition: [d: 0.9]))).first == d,
               "Habits break ties between equally good matches")
        expect(displayedTabs(rows("notes", tabs: inventory, active: current, context: habitual)).first == c,
               "Having just viewed a tab outweighs a habit for typed text")

        let github = tab("GitHub", "https://github.com/")
        let typo = rows("githbu", tabs: [github])
        expect(typo.first == .newTab(.search("githbu")) && displayedTabs(typo) == [github],
               "A typo guess is offered below the typed search, which stays the Enter default")
        expect(rows("gh", tabs: [github]).first == .tab(github), "Confident initials are the Enter default")
        expect(rows("github", tabs: [github]).filter { $0 == .newTab(.search("github")) }.count == 1,
               "The typed search action is listed once")
        var features = RankingFeatures()
        features[.usage] = 7
        features[.recency] = -.infinity
        expect(features[.usage] == 1 && features[.recency] == 0, "Signals are clamped to the unit range")
    }

    static func learnedChoices() {
        let meet = tab("Meet - abc-defg-hij", "https://meet.google.com/abc-defg-hij")
        let notes = tab("Standup notes", "https://docs.example.com/standup", index: 2)
        let other = tab("Weather", "https://weather.example.com/", index: 3)
        let inventory = [meet, notes, other]
        func learned(_ picks: Int, _ target: BrowserTab = meet, input: String = "standup") -> RankingContext {
            var affinity = QueryAffinity()
            for _ in 0..<picks { affinity.record(input: input, target: HistoryIdentity.url(target.url)!, at: now) }
            return RankingContext(affinity: affinity.strengths(for: "standup", now: now))
        }
        expect(displayedTabs(rows("standup", tabs: inventory)) == [notes], "Nothing learned lists only text matches")
        let once = rows("standup", tabs: inventory, context: learned(1))
        expect(displayedTabs(once) == [notes, meet],
               "A page chosen once for this text is listed even though its title does not contain it")
        expect(displayedTabs(rows("standup", tabs: inventory, context: learned(3))) == [meet, notes],
               "A page chosen repeatedly for this text comes first")
        let only = rows("standup", tabs: [meet, other], context: learned(1))
        expect(only.first == .tab(meet), "A page chosen before is a confident Enter default")
        expect(!rows("standup", tabs: [meet, other], context: learned(1)).contains(.tab(other)),
               "Learning about one page does not list unrelated tabs")
        expect(displayedTabs(rows("standup", tabs: inventory, active: meet, context: learned(3))) == [notes],
               "A learned page that is already on screen is still never offered")
        expect(rows("", tabs: inventory, context: learned(3)).first == .tab(meet) && displayedTabs(rows("", tabs: inventory, context: learned(3))) == inventory,
               "Learned text plays no part in empty input")
        let notesFirst = learned(2, notes)
        expect(displayedTabs(rows("standup", tabs: inventory, context: notesFirst)) == [notes],
               "Choosing the text match again keeps it first and lists nothing new")
    }

    static func enterDefault() {
        let guide = tab("Git rebase - how to use it", "https://www.atlassian.com/git/tutorials/rebase")
        let exact = tab("How to use git rebase", "https://git-scm.com/docs/rebase", index: 2)
        let question = "how to use git rebase"
        expect(rows(question, tabs: [guide]).first == .newTab(.search(question)) && displayedTabs(rows(question, tabs: [guide])) == [guide],
               "A question whose words are only scattered over a title searches, offering the tab below")
        expect(rows(question, tabs: [guide, exact]).first == .tab(exact), "A title holding the whole question is the default")
        expect(rows("git rebase", tabs: [guide]).first == .tab(guide), "Two words that are not a question find the tab")
        expect(QueryIntent.isQuestion("jak ugotować makaron") && QueryIntent.isQuestion("rebase vs merge?")
               && QueryIntent.isQuestion("best pizza in krakow"),
               "Polish question words, a question mark and long phrases read as questions")
        expect(!QueryIntent.isQuestion("how") && !QueryIntent.isQuestion("git rebase") && !QueryIntent.isQuestion("what?"),
               "Single words and short phrases are not questions")
        var asked = QueryAffinity()
        asked.record(input: question, target: HistoryIdentity.url(guide.url)!, at: now)
        expect(rows(question, tabs: [guide], context: RankingContext(affinity: asked.strengths(for: question, now: now))).first == .tab(guide),
               "A question answered by a tab before goes to that tab")

        let github = tab("GitHub", "https://github.com/")
        var fresh = QueryAffinity()
        fresh.record(input: "github", target: QueryAffinity.newTab, at: now)
        expect(rows("github", tabs: [github]).first == .tab(github), "An open matching tab is the default")
        expect(rows("github", tabs: [github], context: RankingContext(affinity: fresh.strengths(for: "github", now: now))).first
               == .newTab(.search("github")),
               "Having chosen a new tab for this text before makes it the default, with the tab still listed")
        var mixed = fresh
        for _ in 0..<3 { mixed.record(input: "github", target: HistoryIdentity.url(github.url)!, at: now) }
        expect(rows("github", tabs: [github], context: RankingContext(affinity: mixed.strengths(for: "github", now: now))).first
               == .tab(github), "A tab chosen more often for the text than a new tab stays the default")
        let typed = rows("github", tabs: [github], context: RankingContext(affinity: fresh.strengths(for: "github", now: now)))
        expect(typed.filter { $0 == .newTab(.search("github")) }.count == 1, "The typed action still appears once")
        expect(!TabRanker.prefersTyped(query: "", best: nil, context: RankingContext()), "Empty input never prefers typed text")
    }

    static func currentTab() {
        let current = tab("Swift reference", "https://example.com/swift")
        let other = tab("Swift forums", "https://example.com/forums", index: 2)
        let onlyCurrent = rows("swift reference", tabs: [current, other], active: current)
        expect(!onlyCurrent.contains(.tab(current)), "The tab on screen is never offered as a destination")
        expect(onlyCurrent.first == .newTab(.search("swift reference")),
               "When only the current page matches, Enter searches in a new tab")
        expect(displayedTabs(rows("swift", tabs: [current, other], active: current)) == [other],
               "Other matching tabs are still offered")
        let visited = rows("swift", tabs: [current], visits: [visit("Swift reference", current.url)], active: current)
        expect(!visited.contains(where: { if case .history = $0 { return true }; return $0 == .tab(current) }),
               "History cannot bring back the page already on screen")
        expect(!rows("swift", tabs: [current, other]).contains(where: { !$0.isSelectable }),
               "Matching open tabs have no section header")
    }

    static func navigation() {
        let list: [SearchRow] = [
            .section(.recent), .tab(tab("A", "https://example.com/a")),
            .section(.recent), .recentSearch(search("a query")),
            .section(.history), .history(visit("B", "https://example.com/b")),
            .section(.google), .suggestion("a suggestion")
        ]
        expect(SearchSection.recent.rawValue == "Recent Searches", "Recent searches have a distinct section label")
        expect(list.enumerated().allSatisfy { $0.offset.isMultiple(of: 2) ? !$0.element.isSelectable : $0.element.isSelectable },
               "Only content rows, never section headers, are selectable")
        expect(ResultNavigation.first(in: list) == 1, "Initial selection skips the leading header")
        expect(ResultNavigation.next(in: list, from: 1, step: 1) == 3, "Down arrow skips a recent-search header")
        expect(ResultNavigation.next(in: list, from: 3, step: 1) == 5, "Down arrow skips a history header")
        expect(ResultNavigation.next(in: list, from: 5, step: 1) == 7, "Down arrow skips a Google header")
        expect(ResultNavigation.next(in: list, from: 7, step: -1) == 5, "Up arrow skips a Google header")
        expect(ResultNavigation.next(in: list, from: 5, step: -1) == 3, "Up arrow skips a history header")
        expect(ResultNavigation.next(in: list, from: 3, step: -1) == 1, "Up arrow skips a recent-search header")
        expect(ResultNavigation.next(in: list, from: 1, step: -1) == 1, "Up arrow clamps at the first selectable row")
        expect(ResultNavigation.next(in: list, from: 7, step: 1) == 7, "Down arrow clamps at the final selectable row")
        expect(ResultNavigation.next(in: list, from: -1, step: 1) == 1, "Invalid previous selection recovers to the first row")
        expect(ResultNavigation.next(in: list, from: 0, step: 1) == 1, "Navigation from a header finds selectable content")
        expect(ResultNavigation.next(in: list, from: 1, step: 0) == nil, "Unsupported zero navigation step is rejected")
        expect(ResultNavigation.next(in: list, from: 1, step: 2) == nil, "Unsupported multi-row navigation step is rejected")
        expect(ResultNavigation.first(in: []) == nil, "Empty lists have no initial selection")
        expect(ResultNavigation.next(in: [], from: 0, step: 1) == nil, "Empty lists have no next selection")
        expect(ResultNavigation.first(in: [.section(.recent), .section(.google)]) == nil,
               "Headers alone cannot become the initial selection")
        expect(ResultNavigation.next(in: [.section(.history)], from: 0, step: 1) == nil,
               "Headers alone cannot become a navigated selection")
        expect(SearchRow.section(.google).destination == nil, "Headers never execute a search")
    }

    static func clickActivation() {
        let list: [SearchRow] = [
            .section(.recent), .tab(tab("A", "https://example.com/a")),
            .section(.recent), .recentSearch(search("a query")),
            .section(.history), .history(visit("B", "https://example.com/b")),
            .newTab(.search("raw query")), .section(.google), .suggestion("a suggestion")
        ]
        for index in [1, 3, 5, 6, 8] {
            expect(ResultActivation.allowsClick(in: list, clickedRow: index, selectedRow: index, keyboardEvent: false),
                   "A mouse click activates each selectable row type: \(index)")
            expect(!ResultActivation.allowsClick(in: list, clickedRow: index, selectedRow: index, keyboardEvent: true),
                   "Keyboard selection changes never activate a selectable row: \(index)")
        }
        for index in [0, 2, 4, 7] {
            expect(!ResultActivation.allowsClick(in: list, clickedRow: index, selectedRow: index, keyboardEvent: false),
                   "Even a selected section header cannot activate a result: \(index)")
            expect(!ResultActivation.allowsClick(in: list, clickedRow: index, selectedRow: 1, keyboardEvent: false),
                   "A section-header click cannot activate the earlier selected content row: \(index)")
        }
        expect(!ResultActivation.allowsClick(in: list, clickedRow: 3, selectedRow: 1, keyboardEvent: false),
               "A clicked row that differs from the selected row cannot activate the previous choice")
        expect(!ResultActivation.allowsClick(in: list, clickedRow: 1, selectedRow: -1, keyboardEvent: false),
               "An unselected result cannot activate through a stale clicked-row index")
        expect(!ResultActivation.allowsClick(in: list, clickedRow: -1, selectedRow: 1, keyboardEvent: false),
               "A click outside table rows cannot activate the selected result")
        expect(!ResultActivation.allowsClick(in: list, clickedRow: -1, selectedRow: -1, keyboardEvent: false),
               "Matching invalid negative indices cannot activate a row")
        expect(!ResultActivation.allowsClick(in: list, clickedRow: list.count, selectedRow: list.count, keyboardEvent: false),
               "Matching out-of-range indices cannot activate a row")
        expect(!ResultActivation.allowsClick(in: [], clickedRow: 0, selectedRow: 0, keyboardEvent: false),
               "Empty results cannot activate a row")
        expect(!ResultActivation.allowsClick(in: [], clickedRow: -1, selectedRow: -1, keyboardEvent: true),
               "Keyboard actions are harmless even with empty results and invalid indices")
    }

    static func selectionRetention() {
        let previous = search("Łódź trips", days: 2)
        let updated = search("LODZ TRIPS", count: 8)
        expect(SearchRow.retainedSelection(of: .recentSearch(previous), in: [
            .section(.recent), .recentSearch(search("other")), .recentSearch(updated)
        ]) == 2, "Recent query selection survives refreshed timestamps, counts and normalization")
        expect(SearchRow.retainedSelection(of: .recentSearch(previous), in: [
            .recentSearch(updated), .recentSearch(search("lodz trips", count: 2))
        ]) == nil, "Ambiguous normalized recent-query selection is not guessed")
        expect(SearchRow.retainedSelection(of: .recentSearch(previous), in: [.recentSearch(search("different"))]) == nil,
               "Removed recent queries do not retain unrelated rows")

        let previousVisit = visit("Old title", "https://EXAMPLE.com:443/", days: 30)
        let updatedVisit = visit("New title", "https://example.com", count: 5)
        expect(SearchRow.retainedSelection(of: .history(previousVisit), in: [
            .section(.history), .history(updatedVisit)
        ]) == 1, "History selection survives changed titles, usage dates and canonical URL spelling")
        expect(SearchRow.retainedSelection(of: .history(visit("Previous invalid", "about:blank")), in: [
            .history(visit("Different invalid", "file:///private/synthetic-history"))
        ]) == nil, "Nil URL identities cannot retain selection of an unrelated invalid history row")
        expect(SearchRow.retainedSelection(of: .suggestion("Łódź Train"), in: [
            .section(.google), .suggestion("lodz train")
        ]) == 1, "Prediction selection survives equivalent normalized spelling")
        expect(SearchRow.retainedSelection(of: .suggestion("work"), in: [.suggestion("work tools")]) == nil,
               "A changed prediction cannot inherit a selected different query")
        let unrelated = SearchRow.tab(tab("Unrelated", "https://example.com/unrelated"))
        expect(SearchRow.retainedSelection(of: .suggestion("Łódź tools"), in: [
            unrelated, .section(.recent), .recentSearch(search("LODZ TOOLS"))
        ]) == 2, "Late history promotes a selected prediction without changing the chosen normalized query")
        expect(SearchRow.retainedSelection(of: .recentSearch(search("Łódź tools")), in: [
            unrelated, .suggestion("lodz tools")
        ]) == 1, "Removing local history preserves a selected equivalent remote prediction")
        expect(SearchRow.retainedSelection(of: .suggestion("Łódź tools"), in: [
            .recentSearch(search("lodz tools")), .recentSearch(search("LODZ TOOLS", count: 2))
        ]) == nil, "A query promoted to duplicate equivalent recent rows is not guessed")
        expect(SearchRow.retainedSelection(of: .suggestion("Łódź tools"), in: [
            .recentSearch(search("lodz tools")), .suggestion("LODZ TOOLS")
        ]) == nil, "Equivalent query targets across categories remain ambiguous")

        let recoveredTab = tab("Updated title", "https://example.com", window: 4, index: 3)
        expect(SearchRow.retainedSelection(of: .history(previousVisit), in: [
            unrelated, .section(.history), .tab(recoveredTab)
        ]) == 2, "Refreshed open tabs promote a selected history URL without changing its destination")
        expect(SearchRow.retainedSelection(of: .history(previousVisit), in: [
            .tab(recoveredTab), .tab(tab("Another title", "https://EXAMPLE.com:443/", window: 7))
        ]) == nil, "A history destination promoted to multiple open tabs is not guessed")
        expect(SearchRow.retainedSelection(of: .history(previousVisit), in: [
            .history(updatedVisit), .tab(recoveredTab)
        ]) == nil, "Duplicate canonical URL targets across history and tab categories remain ambiguous")
        expect(SearchRow.retainedSelection(of: .history(visit("Invalid", "about:blank")), in: [
            .tab(tab("Unrelated invalid", "file:///private/synthetic-history"))
        ]) == nil, "Invalid URLs cannot become cross-category promoted selections")

        let selected = tab("Selected", "https://example.com/a", window: 8, index: 5)
        let moved = tab(selected.title, selected.url, window: 8, index: 4)
        let duplicate = tab(selected.title, selected.url, window: 8, index: 6)
        let otherWindow = tab(selected.title, selected.url, window: 9, index: 4)
        expect(SearchRow.retainedSelection(of: .tab(selected), in: [.section(.history), .tab(moved)]) == 1,
               "A moved tab retains selection when uniquely identifiable")
        expect(SearchRow.retainedSelection(of: .tab(selected), in: [.tab(otherWindow), .tab(moved)]) == 1,
               "Matching tabs in other windows do not steal a moved-tab selection")
        expect(SearchRow.retainedSelection(of: .tab(selected), in: [.tab(moved), .tab(duplicate)]) == nil,
               "Ambiguous duplicate tabs are not guessed after a move")
        expect(SearchRow.retainedSelection(of: .tab(selected), in: [.tab(duplicate), .tab(selected)]) == 1,
               "An exact selected-tab identity takes priority over duplicate-looking tabs")
        let raw = SearchRow.newTab(.search("work"))
        expect(SearchRow.retainedSelection(of: raw, in: [.suggestion("work tools"), raw]) == 1,
               "Late predictions do not change the selected raw-query action")
        expect(SearchRow.retainedSelection(of: raw, in: [.newTab(.search("different"))]) == nil,
               "Editing the query does not retain an unrelated raw-query action")
    }
}
