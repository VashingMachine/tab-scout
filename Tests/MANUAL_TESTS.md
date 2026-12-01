# Manual QA

Automated tests exercise deterministic cache, matching, and favicon behavior. These checks cover macOS permissions, real Safari interaction, keyboard-hook behavior, visual rendering, and perceived performance.

Use a throwaway Safari window and public fixture pages. Record the macOS/Safari version, build revision, tab count, whether caches are cold or warm, and the result of each section. Close only tabs created for the test.

## Setup And Permissions

1. Run `bash test.sh` and `bash build.sh`. Install the app in a stable location and launch one copy.
2. Before granting permissions, verify that the menu and the Setup page of Settings remain usable and show the missing access. Grant each permission in System Settings and confirm its step ticks itself off within two seconds, without clicking in the window. Relaunch with Safari and Chrome running and confirm both show Allowed at once, without a prompt. In a throwaway Chrome profile, click **Add to Chrome**, add the extension and confirm the step ticks off and the window comes back; with it already added, **Add to Profile** keeps the check mark. Click **Open Settings** on the keyboard step: a panel with Tab Scout's icon sits centered under System Settings, follows the window when it moves, hides while another app is in front and when System Settings closes. Drag the icon into the list: the panel closes and Settings returns with the step ticked. Repeat for Full Disk Access from Browser History. A failed Safari read should offer a useful error without hanging the UI.
3. Grant device-control / Accessibility and Safari Automation access. On macOS 27+, confirm that setup refers to Device Control and Data Access; on older systems, Accessibility.
4. Open search and confirm that real Safari tabs load. Check that preview mode does not ask for permission, contact sites, or change Safari.
5. Disable Safari Automation access and try a refresh. Confirm that an error is shown and unavailable data is not treated as a successful empty session. Restore permission.
6. For a rebuilt ad-hoc binary, check whether macOS retained the old executable's permission. Remove/re-add the current app when required. A toggled Settings switch alone is not proof that the event hook is authorized.

## Shortcuts And Actions

1. Physically press Cmd+T with Safari frontmost. Confirm one search panel opens and no blank Safari tab is created. UI-automation key events may target an app directly and bypass the session hook, so they are not a substitute for this test.
2. Hold Cmd+T briefly. Confirm repeat events do not create multiple panels or Safari tabs.
3. Press Escape, then open and cancel with Cmd+T. Confirm neither cancellation changes Safari tabs.
4. Type a distinctive part of an existing title. Check case-insensitive, diacritic-insensitive, multiword, hostname, and URL-path queries. Use Up/Down and Enter to select the intended tab; check mouse selection too.
5. Confirm that selecting an existing tab changes Safari's active tab/window without increasing the tab count.
6. Enter a unique no-match query. Confirm a single new tab opens with Safari's configured search provider, not a hard-coded engine.
7. Enter `https://example.com/`, a bare hostname, and an empty query's **New tab** row. Confirm respectively a URL tab, an HTTPS URL tab, and one native tab using Safari's **New tabs open with** setting. With Start Page configured, its sections and background should render instead of a forced `about:blank`. Repeat with whitespace-only input and Cmd+Enter. In a throwaway setup, test another new-tab preference and restore it afterward.
8. Use Cmd+Enter while matching tabs exist. Confirm one additional tab opens rather than switching to a match. Repeat with Shift+Enter. Hold Shift: the query's open or search row must move to the top at once, selected, and return to its place on release.
9. Confirm Cmd+Shift+T still reopens Safari's last closed tab. In another app, confirm Cmd+T retains that app's normal behavior.
10. Disable **Capture Cmd+T in Safari**. Confirm Safari's normal new-tab command returns; re-enable it and repeat the physical-key test.
11. Test a minimized Safari window and a fullscreen Safari window. The selected tab's window should become usable and the panel should not remain stranded behind it.
12. In a throwaway session with no Safari windows, choose the empty-query action. Confirm Safari's native **New Tab** command opens one window with one tab, without an extra empty tab. Compare its page with Safari's own File > New Tab command. With two windows, verify the action opens in the palette's target window. Do not close or replace the user's existing windows to create these fixtures.
13. Switch from tab A to tab B with Tab Scout, then press Cmd+T, Enter. Confirm Safari returns to A; repeat and confirm it returns to B. Confirm the empty-input first row is labelled **Previous tab** and that Down, Enter still opens a native new tab.
14. Open a new tab showing the Start Page and press Cmd+T. Enter an address, then repeat with a search and with a history or suggestion row. Each must load in that tab, leaving the tab count unchanged; the address row reads **This empty tab**. Choosing **New tab** or Cmd+Enter with empty input must keep the empty tab without adding another. On a tab showing a page, the same actions must still open a new tab.
15. With Chrome and Safari running, press Cmd+T in Chrome. Confirm the palette opens over Chrome, lists only Chrome's tabs (of the profile in front, with the extension in each profile) and omits incognito tabs. Press Cmd+T in Safari and type the title of a tab open only in Chrome: it must not be listed, and Enter must never bring Chrome forward. Repeat right after switching apps with Cmd+Tab, pressing Cmd+T as fast as you can.
16. In Chrome, enter an address and a search. Each must open in a new Chrome tab, the search on Google. On Chrome's empty new-tab page, both must load in that tab instead. Choose **New tab**: Chrome's own new-tab page opens.
17. Quit Chrome with the palette closed, then press Cmd+T in Safari: only Safari tabs are listed and no Chrome error appears. With Chrome's Automation access denied, Safari tabs still appear and the footer names Chrome as unavailable.
18. With Full Disk Access and **Use Browser History** on, open **History Profiles**. Every Safari and Chrome profile must be listed by its name and checked. Type a page visited only in Chrome, then one visited only in a second profile: each appears under History. Uncheck that profile: its pages disappear, and checking it again brings them back.
19. With Chrome running, open the palette on a Safari tab of a signed-in site you also use in Chrome, such as Gmail. Its row shows the site's icon instead of the globe. Turn off **Use Browser History**: the icon returns to whatever the download finds.
20. Restart Tab Scout from a script (for example `task deploy`) while Safari is frontmost, without clicking Tab Scout's menu-bar icon. The first physical Cmd+T must open the palette with the search field focused, and Safari must remain the active app.
21. With two places, press Tab and Shift+Tab in the palette: the pill, dots and color move as for a swipe, around the ends, and the browser comes forward. With one place, Tab does nothing and focus stays in the search field.
22. On a throwaway page in Safari, type `` `m ``: one **move to** row per other place, each with that place's badge, the next place first. Press Enter: the page opens in that place, the original Safari tab closes and that browser is in front. Repeat with Option+Enter: both stay open. Repeat from Chrome to Safari, between two Chrome profiles, to a profile with no window open, and with Option+Tab and an Option+swipe (the footer names the place while Option is held). On a Start Page, `move` says the page cannot be opened there and nothing changes.
23. Quit the target browser's window mid-move, or revoke its Automation access: the palette comes back with the reason and the original tab is still open.
24. Select a tab row and press Command+W: that tab closes in its browser, the next row is selected and the footer says so. Type text, press Command+Delete: the text is cleared and no tab closes. With nothing typed, Command+Delete closes the selected tab. Run `` `undo ``: the tab reopens at the end of its window in the background.
25. Open one page in three throwaway tabs and run `` `dupes ``: the row counted two, two tabs close, the one on screen stays, and `` `undo `` brings both back. Move one of them before pressing Enter: the footer says one had moved and stays open.
26. Run `` `sweep `` right after an update: its row counts only tabs whose pages were last read more than a week ago, and says so when there are none. Open a page read long ago in a new background tab: the count must not grow. `` `sweep 1 `` on the next day must count only tabs not looked at since, never the one on screen.
26a. Run `` `sweep `` and press Enter: the dial opens on a week, or on the time last swept with, and lists the same tabs the row counted, never the one on screen. Turn it with Left and Right, a drag around the ring, a drag up and down on its cap and a two-finger scroll: it clicks from stop to stop (with a tap on a Force Touch trackpad), its bars light up past the pointer and the list follows. Keep two tabs with Space and a click, then press Enter: all but those two close, the footer offers `` `undo ``, and the next `` `sweep ``, Enter, Enter opens and sweeps at that same time. Escape on the dial goes back to the commands; typing edits the command; Tab moves to another place and lists its tabs. `` `sweep 12h `` opens on 12 hours, and Command+Enter on the row sweeps without the dial. Turn below 1h to **all**: every tab but the one on screen is listed, tabs Tab Scout has no record of last. Over a white page behind the palette, in dark mode, the dial's names, ticks and keycaps stay as legible as the footer.
26c. In Zen, pin a tab, put one in a folder and add an essential, all last viewed long ago: `` `sweep all `` lists none of them and the footer counts them as pinned staying. In Chrome with the extension, a pinned tab is skipped the same way. The panel names the space or profile in front, and with Chrome's profiles not told apart only the front window's tabs are listed.
26b. In Zen with two spaces, note a tab's age in `` `sweep ``, switch to the other space and back a few times, and open `` `sweep `` again: the age has kept growing, never reset to minutes. Close a tab in the other space and wait half a minute: it no longer counts.
27. In Chrome with the extension: play sound in two tabs and run `` `mute ``: both are muted and the footer counts them; run it again with nothing playing: both get their sound back, and a tab muted by hand stays muted. Run `` `group ``, then `` `ungroup ``: the groups are gone and the tabs are where they were. With an extension loaded before the update, both commands say to reload it.
28. With Chrome in front, start a second copy that hands over and exits (`open -na "Google Chrome" --args --profile-directory=Default`), then press Cmd+T: the palette still opens over Chrome with its tabs listed at once and the previous-tab row intact.
29. Press Cmd+T, Enter in Chrome while Safari is slow or showing a dialog: the switch must not wait for Safari.
30. In **Settings > Profiles & Swipe**, press **Customize** on a place. Drag its dot over the field: the strip above, the badge and the card follow at once. Add a second and third color, drag each, press the harmony button a few times, pick a blend from the last page of swatches, move **Strength** and **Texture** to both ends and choose each pattern. Open the palette: its wash blends the colors from the place's name outward, as the strip showed, in light and dark. **Automatic** brings the first look back; a look survives quitting Tab Scout.
31. In **Settings > General**, turn on **Christmas Theme**: snow starts falling behind the cards. Open the palette in light and dark: snow drifts down behind the results and thins out toward the footer, the lights along the top twinkle each in their own time, snow lies on the line under the search field and the magnifier wears its hat, clear of the gold bulb above it. Nothing covers the typed text, a place's name or the results, and clicks, drags of the palette and sideways swipes work as before. Leave the palette open for a minute: typing and scrolling stay smooth. Turn on Reduce Motion in System Settings: the snow and the lights stop at once. Turn the theme off: everything is gone at once, and stays gone after quitting Tab Scout.

## Native Panel Placement

1. Move and resize a throwaway Safari window away from the screen center. Open search and confirm the floating panel is centered on that window, with no vertical offset. Close it, move Safari again, and reopen; placement must follow the current window.
2. With two Safari windows, focus each in turn and reopen the panel. Placement must follow the focused window, not the other window or the pointer's display.
3. On multiple displays, test Safari on each display, including displays left of or above the primary display. Leave the pointer on another screen; the panel must still follow Safari.
4. Place Safari near display edges or partly offscreen. The panel should stay within the usable display area, avoiding the menu bar and Dock. A spanning window uses the display containing the greatest part of Safari.
5. Test fullscreen Safari and unavailable window geometry. Fullscreen uses the actual window center; unavailable or wholly offscreen bounds fall back to a usable screen center. The Safari window itself must never move or resize.

## Tab Cache And Refresh Races

1. Quit and reopen Tab Scout to start with a cold in-memory tab cache. Open the panel. While Safari responds, typing and canceling must stay responsive.
2. Close and reopen within 5 seconds. Results should be immediately available from the fresh snapshot, without an empty-list flash or a loading-only screen.
3. After 5 seconds but before 2 minutes, reopen. Cached results should be available during the background refresh and then update in place.
4. While the panel is closed, create, rename, move, and close fixture tabs in Safari. On reopening, verify that refreshed results reflect those changes. Type during the refresh; the current query must not be reset.
5. Close or reorder a tab after it appears in cached results, then select it. A moved tab should be located by identity; a closed tab must not accidentally activate whichever tab inherited its index.
6. Open the panel, immediately cancel it, and reopen with a different query while a Safari read is still in flight. Late callbacks must not reopen the old panel, restore an old query, or overwrite a newer result.
7. Trigger refresh repeatedly during a slow inventory read. Confirm one logical read is shared and the app remains responsive. Use instrumented test builds if subprocess counts need to be measured.
8. Make Safari unresponsive long enough for a refresh to fail. A bounded, still-usable cached snapshot may remain visible with an error, but a snapshot beyond the 2-minute stale limit must not be shown as current results.
9. Leave Safari inactive for more than 2 minutes and reopen. Confirm expired tab data is not offered as an indefinitely reusable snapshot.
10. Quit Safari. Confirm the previous snapshot is cleared. Relaunch Safari and verify a fresh inventory is used, including when the new session's tab ordering differs.
11. Switch between Safari and other apps. Background prewarming should only occur under the documented active-Safari/permission conditions and should not generate unexpected permission prompts.

## Favicons And Layout

1. With a cold favicon cache, open tabs on public sites with declared PNG/ICO icons. The rows should appear immediately with fallback icons and update without shifting titles or row heights.
2. Check declared root-relative and same-origin absolute icon URLs. Test a site that only provides `/favicon.ico`, and one with no usable icon. The latter must keep the fallback without endless retries.
3. Open multiple tabs on the same origin. Verify they use the same icon and share the lookup rather than starting one request per tab.
4. Filter quickly between unrelated sites while icons load. An image response for a previous row must not appear beside a different site's tab.
5. Close and reopen the panel, then restart Tab Scout. Cached icons should render without repeated network requests until their cache entry expires.
6. Test offline mode and failed/invalid image responses. Typing, selection, and tab switching must remain usable, and the fallback must remain visible.
7. Check SVG-only, very large, malformed, and non-image responses. These must not crash the app or cause unbounded loading. Supported images should preserve their aspect ratio rather than being stretched.
8. Verify icon visibility in light/dark appearance and on a Retina display. Test long titles, long hostnames, and untitled tabs; text must truncate cleanly without colliding with icons or neighboring rows.
9. Check a non-web tab and a local/private-address fixture. The fallback should render without favicon requests to that address.
10. If Safari exposes a private-window fixture, confirm the documented behavior and privacy caveat. Do not claim the app can distinguish private tabs when the scripting interface does not provide that distinction.

## Favicon Network And Disk Policy

Use an injected local transport in automated tests for private addresses; do not relax production address restrictions to perform these checks.

1. Inspect request URLs for a public fixture tab whose URL includes a path, query, and fragment. The homepage discovery request must use only the origin root, not the current tab's full URL.
2. Confirm that requests contain no Safari cookies, authorization, or full-tab-URL referrer. The fixture site's logged-out icon should be used rather than reading Safari's login state.
3. Offer a cross-origin declared icon or redirect. Confirm it is rejected, including attempts to redirect to a private/local address.
4. Verify discovery does not contact third-party favicon aggregators. Inspect origin metadata and disk output: tab titles and complete browsing URLs must not be written as cache records.
5. Use a controlled clock to exercise the 7-day positive and 1-hour negative expiration boundaries. Requests should resume after expiration, not on every panel open.
6. Populate more than 256 cache entries in automated fixtures. Verify eviction keeps disk and memory bounded and retains valid remaining records.
7. Corrupt or remove a cached image/metadata file between launches. The app must recover with a fallback or a new lookup, not crash or display another site's icon.
8. Confirm a request failure is negatively cached and does not create a request storm when several matching rows redraw.

## Performance

Measure rather than asserting a universal latency target. Safari inventory cost varies by Mac and session size.

1. Record time from physical Cmd+T to the first usable result for a cold launch, a fresh warm reopen, and a stale-but-usable reopen. Repeat each case at least 10 times and record median and slowest values.
2. Repeat with a small session and a large fixture session. Warm first-result latency should stay independent of favicon downloads and should not wait for a Safari subprocess.
3. Type a query rapidly with hundreds of fixture tabs. The input must track typing smoothly; result ranking should be stable and the UI should not issue one Safari read per keystroke.
4. Compare requests on the first favicon display, repeated panel opens, and an app restart. Repeated opens should use the memory/disk cache rather than refetching every icon.
5. Observe activity with Safari inactive and the panel closed. There must not be continuous favicon fetching or uncontrolled tab-inventory processes.

## Startup And Cleanup

1. Enable **Start at Login**. Verify its menu state matches macOS's login item state, then disable it and confirm the reverse.
2. Relaunch Tab Scout with Safari already running. Confirm caches and permission state initialize without reopening old search text.
3. Quit the app. Verify Cmd+T returns to Safari immediately and no helper inventory process remains indefinitely.
4. Remove only the fixture tabs and any fixture favicon data. Keep the user's existing Safari session and permissions intact unless the test explicitly changed them.

## Firefox And Zen

These need the browser itself and a person at the keyboard. Run `/usr/bin/python3 Tests/FirefoxLive/run.py` first, and again with `"/Applications/Zen Browser.app"`: it proves the extension's commands in a hidden copy of each browser.

1. Before the extension is added, press Cmd+T in Firefox and in Zen. The browser's own new tab must open, and Tab Scout's palette must not.
2. On the Setup page, click **Add to Zen** (after setting `xpinstall.signatures.required` to `false` in `about:config`, unless the extension is signed). Zen must ask whether to add Tab Scout, and the step must tick itself off once you agree. With an unsigned extension, **Add to Firefox** must open `about:debugging` and show the package in Finder.
3. Press Cmd+T in the browser. The palette must list only that browser's tabs, the tab on screen left out, the previous tab first after switching tabs a few times.
4. Pick a tab in another window, and in Zen one in another workspace. The window, and the workspace, must come forward with the tab on screen.
5. Type an address, a search and nothing, with Enter each time: the address opens in a new tab, the search uses the browser's own search engine, and New tab opens its new-tab page. On an empty new tab, an address must open in that tab.
6. Close a tab with Command+W in the palette, then run `` `undo ``. Run `` `dupes `` with a page open twice, and `` `mute `` with a tab playing sound.
7. With Safari or Chrome open too, swipe sideways to and from Firefox and Zen, and move a tab with Option held. The page must open in the other browser and the original close.
8. Open a private window with a few tabs. None of them may be listed, also after allowing the extension in private windows.
9. Quit and reopen the browser. Cmd+T must work again without adding anything; in Firefox with a temporarily loaded extension it must be the browser's own until the extension is loaded again.
10. Turn the extension off in the browser's add-ons. Cmd+T must become the browser's own within a moment, and the Setup page must say the extension is not connected.
11. In Zen with two or more spaces and Full Disk Access granted, press Cmd+T. The pill must name the space in front, with one dot per space, and only that space's tabs and the essentials may be listed. Switch space in Zen and press Cmd+T again: the pill and the tabs must follow.
12. Swipe to another space, and press Tab to go on to the next. Zen must go to each space as its own Spaces menu does, and the list must fade once to that space's tabs. Try a space with no tabs, a space with an emoji, and the first and last space.
13. Run `` `move `` to another space, and again with Option+Enter. The page must open in the other space; the original must be gone without Option and still there with it.
14. From Safari, move a tab to a Zen space that is not in front. Zen must switch to that space and open the page there.
15. In Zen with `extensions.experiments.enabled` still off, the Setup row must say which setting `` `group `` needs, and `` `group `` must open the Setup page. Turn the setting on in `about:config` and restart Zen: the row must say that `` `group `` sorts tabs into folders.
16. With several loose tabs about two or three topics, run `` `group ``. The palette must close and each topic must become a folder among the space's pinned tabs, named for it, holding its tabs; pinned tabs, essentials and folders made by hand must be as they were. Cmd+T must still list the tabs in the folders.
17. Run `` `ungroup ``. The footer must count the folders and tabs, the folders `` `group `` made must be gone and their tabs loose again in the order they had in the folders, and a folder made by hand must still be there. Run `` `group `` in one space, switch to another and run `` `ungroup ``: nothing may change until it is run in the first space. Restart Zen between `` `group `` and `` `ungroup `` once.
18. In Zen, and again in Firefox, type `about:`. Every page the browser lists at `about:about` must be offered, `about:config` first, with no earlier search and no Google suggestion among them. Press Enter: `about:config` must open in a new tab with the browser in front. Type `about:pro` and pick `about:processes`; type `about:preferences#privacy`, then `about:blank`, with Enter each time: each must open as typed. With `about:config` open in a background tab, type `about:config`: the first row must be that tab, and Enter must switch to it without opening another. In Safari and Chrome the same text must stay a search.
