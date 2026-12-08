#!/bin/bash
set -euo pipefail
SOURCE_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK_DIR="${TAB_SCOUT_WORK_DIR:-$SOURCE_DIR/.build}/tests"
mkdir -p "$WORK_DIR"
# Everything that decides which results appear and in what order.
RANKING=("$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/History.swift" "$SOURCE_DIR/Sources/SearchResults.swift"
    "$SOURCE_DIR/Sources/Commands.swift" "$SOURCE_DIR/Sources/SweepAge.swift"
    "$SOURCE_DIR/Sources/HistoryRanking.swift" "$SOURCE_DIR/Sources/TabRanking.swift"
    "$SOURCE_DIR/Sources/QueryAffinity.swift" "$SOURCE_DIR/Sources/FocusTracking.swift"
    "$SOURCE_DIR/Sources/RelatedTabs.swift" "$SOURCE_DIR/Sources/Habits.swift" "$SOURCE_DIR/Sources/SemanticSearch.swift"
    "$SOURCE_DIR/Sources/PageText.swift" "$SOURCE_DIR/Sources/RankTraining.swift")
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Tests/CoreTests.swift" -o "$WORK_DIR/CoreTests"
"$WORK_DIR/CoreTests"
for SUITE in Cache Performance; do
    /usr/bin/xcrun swiftc -swift-version 5 -O "$SOURCE_DIR/Sources/Core.swift" \
        "$SOURCE_DIR/Sources/TabStore.swift" "$SOURCE_DIR/Tests/${SUITE}Tests.swift" -o "$WORK_DIR/${SUITE}Tests"
    "$WORK_DIR/${SUITE}Tests"
done
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Sources/History.swift" "$SOURCE_DIR/Sources/SearchResults.swift" "$SOURCE_DIR/Sources/Commands.swift" "$SOURCE_DIR/Sources/SweepAge.swift" \
    "$SOURCE_DIR/Tests/SearchResultsTests.swift" -lsqlite3 -o "$WORK_DIR/SearchResultsTests"
"$WORK_DIR/SearchResultsTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/Commands.swift" "$SOURCE_DIR/Sources/SweepAge.swift" \
    "$SOURCE_DIR/Tests/CommandTests.swift" -o "$WORK_DIR/CommandTests"
"$WORK_DIR/CommandTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/History.swift" \
    "$SOURCE_DIR/Sources/TabTidy.swift" "$SOURCE_DIR/Tests/TabTidyTests.swift" -lsqlite3 -o "$WORK_DIR/TabTidyTests"
"$WORK_DIR/TabTidyTests"
GROUPING=("$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/RelatedTabs.swift" "$SOURCE_DIR/Sources/TabGrouping.swift")
/usr/bin/xcrun swiftc -swift-version 5 "${GROUPING[@]}" "$SOURCE_DIR/Tests/TabGroupingTests.swift" -o "$WORK_DIR/TabGroupingTests"
"$WORK_DIR/TabGroupingTests"
/usr/bin/xcrun swiftc -swift-version 5 "${GROUPING[@]}" "$SOURCE_DIR/Sources/NativeMessaging.swift" "$SOURCE_DIR/Sources/ExtensionLink.swift" \
    "$SOURCE_DIR/Sources/ChromeExtensionLink.swift" "$SOURCE_DIR/Tests/ChromeLinkTests.swift" -o "$WORK_DIR/ChromeLinkTests"
"$WORK_DIR/ChromeLinkTests" "$SOURCE_DIR/Resources/ChromeExtension/manifest.json"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/NativeMessaging.swift" \
    "$SOURCE_DIR/Sources/ExtensionLink.swift" "$SOURCE_DIR/Sources/FirefoxLink.swift" "$SOURCE_DIR/Tests/FirefoxLinkTests.swift" \
    -o "$WORK_DIR/FirefoxLinkTests"
"$WORK_DIR/FirefoxLinkTests" "$SOURCE_DIR/Resources/FirefoxExtension/manifest.json" "$SOURCE_DIR/Resources/ZenExtension/manifest.json"
# The helper only passes messages on, so it is just built here; the link tests cover its framing.
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/ChromeHost/main.swift" "$SOURCE_DIR/Sources/NativeMessaging.swift" \
    -o "$WORK_DIR/TabScoutChromeHost"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/History.swift" \
    "$SOURCE_DIR/Tests/HistoryTests.swift" -lsqlite3 -o "$WORK_DIR/HistoryTests"
"$WORK_DIR/HistoryTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/History.swift" "$SOURCE_DIR/Sources/BrowserHistory.swift" \
    "$SOURCE_DIR/Tests/BrowserHistoryTests.swift" -lsqlite3 -o "$WORK_DIR/BrowserHistoryTests"
"$WORK_DIR/BrowserHistoryTests"
# Optimized, because one of its checks is how fast a long history is listed.
/usr/bin/xcrun swiftc -swift-version 5 -O "$SOURCE_DIR/Sources/History.swift" "$SOURCE_DIR/Sources/BrowserHistory.swift" \
    "$SOURCE_DIR/Sources/HistoryTimeline.swift" "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/BrowserProfiles.swift" \
    "$SOURCE_DIR/Sources/ZenSession.swift" "$SOURCE_DIR/Tests/HistoryTimelineTests.swift" -lsqlite3 -o "$WORK_DIR/HistoryTimelineTests"
"$WORK_DIR/HistoryTimelineTests"
/usr/bin/xcrun swiftc -swift-version 5 -O "${RANKING[@]}" "$SOURCE_DIR/Tests/HistoryRankingTests.swift" \
    -lsqlite3 -o "$WORK_DIR/HistoryRankingTests"
"$WORK_DIR/HistoryRankingTests"
/usr/bin/xcrun swiftc -swift-version 5 "${RANKING[@]}" "$SOURCE_DIR/Sources/LearningStore.swift" "$SOURCE_DIR/Sources/TabTidy.swift" \
    "$SOURCE_DIR/Tests/LearningTests.swift" -lsqlite3 -o "$WORK_DIR/LearningTests"
"$WORK_DIR/LearningTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/History.swift" \
    "$SOURCE_DIR/Sources/FocusTracking.swift" "$SOURCE_DIR/Sources/Habits.swift" \
    "$SOURCE_DIR/Tests/FocusTrackingTests.swift" -lsqlite3 \
    -o "$WORK_DIR/FocusTrackingTests"
"$WORK_DIR/FocusTrackingTests"
/usr/bin/xcrun swiftc -swift-version 5 "${RANKING[@]}" "$SOURCE_DIR/Tests/SemanticSearchTests.swift" \
    -lsqlite3 -o "$WORK_DIR/SemanticSearchTests"
"$WORK_DIR/SemanticSearchTests"
/usr/bin/xcrun swiftc -swift-version 5 -O "${RANKING[@]}" "$SOURCE_DIR/Tests/PageTextTests.swift" \
    -lsqlite3 -o "$WORK_DIR/PageTextTests"
"$WORK_DIR/PageTextTests"
/usr/bin/xcrun swiftc -swift-version 5 "${RANKING[@]}" "$SOURCE_DIR/Sources/TabAssistant.swift" \
    "$SOURCE_DIR/Tests/AssistantTests.swift" -lsqlite3 -o "$WORK_DIR/AssistantTests"
"$WORK_DIR/AssistantTests"
/usr/bin/xcrun swiftc -swift-version 5 -O "${RANKING[@]}" "$SOURCE_DIR/Tests/RankTrainingTests.swift" \
    -lsqlite3 -o "$WORK_DIR/RankTrainingTests"
"$WORK_DIR/RankTrainingTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/RelatedTabs.swift" "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Tests/RelatedTabsTests.swift" -o "$WORK_DIR/RelatedTabsTests"
"$WORK_DIR/RelatedTabsTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Sources/TabFocusHistory.swift" "$SOURCE_DIR/Tests/TabFocusHistoryTests.swift" -o "$WORK_DIR/TabFocusHistoryTests"
"$WORK_DIR/TabFocusHistoryTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/BrowserProfiles.swift" "$SOURCE_DIR/Sources/ProfileSwipe.swift" \
    "$SOURCE_DIR/Sources/PlaceSettings.swift" "$SOURCE_DIR/Sources/PlaceColors.swift" "$SOURCE_DIR/Tests/ProfileTests.swift" -o "$WORK_DIR/ProfileTests"
"$WORK_DIR/ProfileTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" "$SOURCE_DIR/Sources/BrowserProfiles.swift" \
    "$SOURCE_DIR/Sources/ZenSession.swift" "$SOURCE_DIR/Tests/ZenSessionTests.swift" -o "$WORK_DIR/ZenSessionTests"
"$WORK_DIR/ZenSessionTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/ResultKeyboard.swift" \
    "$SOURCE_DIR/Tests/ResultKeyboardTests.swift" -o "$WORK_DIR/ResultKeyboardTests"
"$WORK_DIR/ResultKeyboardTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/PanelPlacement.swift" \
    "$SOURCE_DIR/Tests/PanelPlacementTests.swift" -o "$WORK_DIR/PanelPlacementTests"
"$WORK_DIR/PanelPlacementTests"
/usr/bin/xcrun swiftc -swift-version 5 -O "${RANKING[@]}" "$SOURCE_DIR/Tests/HistoryPerformanceTests.swift" \
    -lsqlite3 -o "$WORK_DIR/HistoryPerformanceTests"
"$WORK_DIR/HistoryPerformanceTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/GoogleSuggestions.swift" \
    "$SOURCE_DIR/Tests/GoogleSuggestionsTests.swift" -o "$WORK_DIR/GoogleSuggestionsTests"
"$WORK_DIR/GoogleSuggestionsTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Sources/SafariNativeNewTab.swift" "$SOURCE_DIR/Tests/SafariNativeNewTabTests.swift" \
    -o "$WORK_DIR/SafariNativeNewTabTests"
"$WORK_DIR/SafariNativeNewTabTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Core.swift" \
    "$SOURCE_DIR/Sources/BrowserBridge.swift" "$SOURCE_DIR/Sources/SafariNativeNewTab.swift" \
    "$SOURCE_DIR/Tests/BridgeTests.swift" -o "$WORK_DIR/BridgeTests"
"$WORK_DIR/BridgeTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/Favicon.swift" \
    "$SOURCE_DIR/Tests/FaviconTests.swift" -o "$WORK_DIR/FaviconTests"
"$WORK_DIR/FaviconTests"
/usr/bin/xcrun swiftc -swift-version 5 "$SOURCE_DIR/Sources/ResultCell.swift" \
    "$SOURCE_DIR/Tests/ResultCellTests.swift" -o "$WORK_DIR/ResultCellTests"
"$WORK_DIR/ResultCellTests"
/usr/bin/osacompile -o "$WORK_DIR/SafariBridge.scpt" "$SOURCE_DIR/Resources/SafariBridge.applescript"
/usr/bin/osascript "$SOURCE_DIR/Tests/BridgeSnapshotTests.applescript" "$WORK_DIR/SafariBridge.scpt"
/usr/bin/osacompile -l JavaScript -o "$WORK_DIR/ChromeBridge.scpt" "$SOURCE_DIR/Resources/ChromeBridge.js"
# Runs the script against a stand-in for Chrome; no browser is touched.
/usr/bin/osascript -l JavaScript "$SOURCE_DIR/Tests/ChromeBridgeTests.js" "$SOURCE_DIR/Resources/ChromeBridge.js"
/usr/bin/osascript -l JavaScript "$SOURCE_DIR/Tests/ChromeExtensionTests.js" "$SOURCE_DIR/Resources/ChromeExtension"
/usr/bin/osascript -l JavaScript "$SOURCE_DIR/Tests/FirefoxExtensionTests.js" "$SOURCE_DIR/Resources/FirefoxExtension" "$SOURCE_DIR/Resources/ZenExtension"
/usr/bin/plutil -lint "$SOURCE_DIR/Resources/Info.plist" "$SOURCE_DIR/Resources/Entitlements.plist"
