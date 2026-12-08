# Tab Scout Native App

Search your open Safari, Chrome, Firefox and Zen tabs with Cmd+T. Switch to a match in its own browser, or open a new tab in the browser you were using when there is no match.

Tab Scout is a native macOS menu-bar app, **not a browser extension**. It uses Safari's and Chrome's local scripting interfaces and a keyboard hook. There are two exceptions. Chrome lets only extensions group and mute tabs, so the `group`, `ungroup` and `mute` commands use a small optional extension (see [Chrome Grouping](#chrome-grouping)). Firefox and Zen offer other apps no scripting for tabs at all, so they are reached through a small extension of their own (see [Firefox And Zen](#firefox-and-zen)). Optional Google predictions and local history ranking make the palette more useful without waiting for a network request. There is no subscription or Apple developer account requirement for a local build.

See the [README](../README.md) for the quick start.

## Requirements

- macOS 13 or later.
- Safari, Google Chrome, Firefox or Zen, in any combination. Firefox and Zen need version 140 or later.
- Xcode 26 or later, or its Command Line Tools, to build from source; the build needs the macOS 26 SDK.
- Device Control and Data Access / Accessibility permission for the Cmd+T hook in Safari and Chrome.
- Automation permission to read and control Safari tabs, and separately Chrome tabs.
- Optional Full Disk Access to include Safari, Chrome, Firefox and Zen browsing history and Chrome's, Firefox's and Zen's site icons. Tab switching, ordinary searches, and Google predictions do not require this permission.

The project uses system frameworks only. It has no package dependencies.

## Build And Install

Follow [Install](../README.md#install) in the README. Its `deploy.sh` builds, signs and installs `/Applications/Tab Scout.app`, or `TAB_SCOUT_INSTALL_APP` when set; later deploys reuse the last location, and a running copy elsewhere is moved to the Trash. It signs with the installed copy's certificate when the keychain has it, otherwise the first Apple Development certificate, otherwise ad hoc; `TAB_SCOUT_SIGN_IDENTITY` overrides the choice. `task deploy` runs the tests first, `task deploy:quick` does not, and `task deploy:plan` only prints the install location and signing.

`bash build.sh` on its own writes the app to `../Tab Scout.app`; temporary compiler and test output stays in `.build/build` and `.build/tests`. Build and test locations can be overridden, which is useful for CI and isolated builds:

```sh
TAB_SCOUT_OUTPUT_DIR="$PWD/build" TAB_SCOUT_WORK_DIR="$PWD/work" bash build.sh
TAB_SCOUT_WORK_DIR="$PWD/work" bash test.sh
```

Local builds are not notarized, and `build.sh` signs ad hoc unless `TAB_SCOUT_SIGN_IDENTITY` names a certificate. Moving or rebuilding the executable can invalidate macOS's stored permission even when its switch still looks enabled. Quit Tab Scout, remove its existing device-control / Accessibility entry, add the current app, enable it, and relaunch. Use a stable install location; do not run multiple copies.

## First Run

Tab Scout opens **Settings** on its **Setup** page on first launch; **Settings…** in the menu and the gear in the palette open it on Setup while Cmd+T still needs something. Each step shows a check mark once it is done, including when it was done in System Settings or Chrome, and the window says **Ready** when Cmd+T works:

1. Click **Open Settings**. System Settings opens on Privacy & Security > Device Control and Data Access (macOS 27+) or Accessibility (earlier macOS), with a small panel below it showing Tab Scout's icon: drag the icon into the list, or turn on **Tab Scout** if it is listed already. The icon is the copy of Tab Scout that is running, so the right app is added. When macOS keeps an old entry after a rebuild, the panel asks to remove it with − first. The panel closes and Settings comes back once Cmd+T works.
2. Click **Allow Access** next to Safari and allow Tab Scout to control Safari. Do the same next to Google Chrome to include its tabs; this opens Chrome. If previously denied, enable the browser under Privacy & Security > Automation > Tab Scout.
3. Optionally click **Add to Chrome** for the `` `group ``, `` `ungroup `` and `` `mute `` commands; see [Chrome Grouping](#chrome-grouping).
   Optionally click **Add to Firefox** or **Add to Zen**, listed when the browser is installed, to search its tabs; see [Firefox And Zen](#firefox-and-zen).
4. Optionally click **Turn On** next to Browser History, then **Open Settings** and drag Tab Scout's icon from the panel below System Settings into the Full Disk Access list. History is read as soon as access is on.
5. Optionally check **Start Tab Scout at login**, then click **Open Search**, or switch to your browser and press Cmd+T.

The shortcut hook starts automatically after permission is granted. Permissions are granted by the user through macOS; the app and tests do not bypass them. The window learns a browser's access without a prompt from macOS when the browser is running, and otherwise once Tab Scout has read its tabs.

**Google Suggestions** and **Use Browser History** are separate toggles in **Settings** and are off on a new installation. Enable either feature only after reviewing the privacy details below. Tab Scout's accepted searches and choices are remembered locally; **Clear Tab Scout History** removes those records.

## Usage

- Type part of a tab title or URL. Matching ignores case and Latin diacritics and supports multiple words.
- Enter activates the selected result. Open-tab matches switch tabs; history URLs open a tab; recent searches and predictions run a search. Up/Down skip section headings; clicking an actionable result activates it.
- With empty input, the top result is the tab you viewed before the current one, so Cmd+T, Enter flips between two tabs. Tab Scout learns which tab is on screen whenever it reads Safari's tabs: each time the panel opens, after each switch it makes, and periodically while Safari is active. A tab you only passed through between reads may be skipped.
- If there is no match, Enter opens a new tab. Addresses open directly; other queries use Safari's configured search provider.
- When the tab on screen is empty (the Start Page, Favorites or `about:blank`), anything that would open a new tab opens in it instead, and the **New tab** action keeps it. Tab Scout checks that the tab is still empty first; if it has loaded a page meanwhile, a new tab opens as usual.
- Cmd+Enter and Shift+Enter always open the query in a new tab, or in the empty tab on screen. Holding Shift alone lists that row first and selects it at once; typing a capital letter or `?` shows it briefly. An empty or whitespace-only query uses Safari's native **New Tab** command and configured new-tab page. With **New tabs open with: Start Page** in Safari Settings > General, it shows the native Start Page with its configured sections and background instead of a forced `about:blank`. The native command also handles opening a tab when Safari has no windows.
- Escape or Cmd+T closes the search panel without an action.
- Tab goes to the next place (Safari, or a Chrome profile) and Shift+Tab to the one before, as a sideways swipe does. With Option held, Tab or the end of a swipe moves the tab on screen there.
- Command+W closes the selected tab in its browser. The palette stays open on the row that follows, and `` `undo `` reopens the tab. While nothing is typed, Command+Delete does the same; with text in the field it deletes to the start of the line as usual.
- The refresh icon requests updated results. The menu-bar menu provides search, shortcut capture, **Settings…**, and quit. **Settings…** holds **Google Suggestions**, **Use Browser History** and its sources, **Search Page Text**, **Clear Tab Scout History**, **Start at Login**, and the palette's places: which are shown, their looks, the swipe mode and its sensitivity. **Customize** on a place opens its look: dots to drag over a field of colors, the first the place's own and up to two more that its wash and badge blend into, ready-made colors and blends, a harmony that sets the other colors around the first, the wash's strength, how much pattern and grain show, and the pattern, with the top of the palette shown as it changes. **Automatic** goes back to the look Tab Scout picks.
- Cmd+T is captured only while Safari or Chrome is active, or Firefox or Zen with Tab Scout's extension connected. Cmd+Shift+T and shortcuts in other apps retain their normal behavior.

## Suggestions And History

Open tabs come first without a heading; **History**, **Recent Searches**, and **Google Suggestions** follow in that order, each in its own section. The tab you are on is never listed, so when it is the only match Enter opens a new tab with your query. Match quality comes first; recent and repeated use improves ordering within comparable local matches. Matching open tabs remain prominent to avoid duplicate tabs. Equivalent history URLs are deduplicated against open tabs, and a locally remembered search is preferred over an identical Google prediction. Clock rows show actual local use dates; generic predictions do not receive invented timestamps.

Turn on **Google Suggestions** for Google's public autocomplete predictions. Requests start after a 180 ms typing debounce and are cancelled when the query changes or the panel closes. Successful responses are kept only in memory for up to 5 minutes, with at most 64 query entries. Predictions arrive after local results and never block tab switching. Late responses cannot replace the query, reopen a closed panel, or silently move a selection the user has already navigated.

These are **Google** suggestions, not automatic discovery of Safari's selected engine. Safari's scripting interface exposes a search command but not provider identity or its Smart Search suggestion rows. Choosing any search result still uses Safari's configured search engine; Google can supply the prediction even if that engine is different. Change Safari's provider in Safari Settings > Search. [Apple: Customize searching](https://support.apple.com/guide/safari/customize-searching-in-safari-ibrwe75c2a3c/mac)

Turn on **Use Browser History** to supplement accepted Tab Scout choices with recent Safari and Chrome visits and recognizable Google searches in visited results URLs. Access is read-only, runs in the background, and is optional. If macOS denies access, tabs, Tab Scout recent searches, and ordinary searches remain usable. To allow it, add the installed app under System Settings > Privacy & Security > Full Disk Access; the Setup page's **Open Settings** shows its icon to drag there. If history is still not read, quit and reopen Tab Scout. Full Disk Access grants broader access to protected app data, not just these history files. macOS also protects Chrome's profile folder, so Chrome history needs the same permission. [Apple: Privacy & Security settings](https://support.apple.com/guide/mac-help/change-privacy-security-settings-mchl211c911f/mac)

Every profile is read: Safari's main `~/Library/Safari/History.db`, each further Safari profile's history in Safari's container, and each Chrome profile listed in Chrome's `Local State`, by the name it has in Chrome. **History Profiles** in the menu turns any of them off; a profile that cannot be read is marked unavailable there while the others still work. Synced history from other devices is not guaranteed to be represented. Each profile's read considers the last 183 days and at most 10,000 visits, and at most 5,000 merged URLs stay in memory; a page visited in several profiles counts every visit. Chrome visits loaded inside another page's frames are left out.

Chrome locks its databases while it runs, so Tab Scout copies `History` and `Favicons`, with any journal or write-ahead log beside them, to a private temporary folder and reads the copy, which is deleted straight after. On APFS the copy is a clone that takes no time or space. Browsers' private database schemas can change; missing or unsupported databases fail without blocking the core workflow. No copy of any browser's database is kept.

See [Safari search research](SAFARI_SEARCH.md) for the documented Safari behavior, primary references, integration limits, and Tab Scout's own ranking policy. Tab Scout does not reproduce Safari's undisclosed ranking algorithm.

## Fast Results And Caching

Tab Scout keeps an indexed tab snapshot in memory. Typing filters that local index; it does not ask Safari for a new inventory on every keystroke.

A usable snapshot appears immediately when the panel opens, and each opening refreshes it in the background so the previous-tab row reflects tab switches made directly in Safari. Background warming treats a snapshot as fresh for 5 seconds. Enter pressed before the first tab list arrives runs once it does; it waits only for the browser the palette opened over, never for the other one, whose tabs are not listed there. Multiple refresh requests share one inventory read. Tab Scout also warms the snapshot when a browser becomes active. While the browser stays active, it reads the list again when the tab on screen is one the snapshot does not have, at most every 15 seconds, and otherwise once a minute.

Snapshots older than 2 minutes are not reused when reopening the panel. The tab cache is cleared when Safari quits and does not survive a Tab Scout restart. Cached results can briefly reflect a tab that was renamed, moved, or closed; selecting a tab checks its identity again rather than blindly selecting a stale index. A failed refresh does not silently invent results.

Favicons load asynchronously, with a system icon as the fallback. Icon loading never blocks typing, result selection, or Safari tab discovery. The favicon cache survives app restarts, keeps up to 256 entries, and expires successful entries after 7 days and unsuccessful lookups after 1 hour. With browser history on, the icons Chrome already shows come first: for each site, the icon most of its pages use, in the size closest to 32 pixels. They stay in memory, are read again at most every 10 minutes, and cover sites that refuse an anonymous download, such as signed-in mail. Safari's own icon cache has no documented format and is not read.

## Privacy

Tab Scout reads the titles and URLs of tabs Safari exposes in its open windows. Inventory snapshots stay in memory and are not written to logs. The two bridge scripts inside the app are read-only, because `osascript` would otherwise save each run's arguments, such as a tab's address, back into them. It does not inspect the contents of your current Safari pages.

After a successful action, Tab Scout stores the accepted search phrase or selected URL/title, use count, and last-use date at `~/Library/Application Support/TabScout/History/choices-v1.json`. It does not record every typed prefix, cancelled selection, or failed action. Local records are retained for up to 183 days and bounded to 1,000 visited URLs and 500 search phrases. **Clear Tab Scout History** deletes these accepted-choice records; it does not erase Safari history or a Google Account's activity.

For `` `sweep ``, Tab Scout keeps when each open web page was first seen open and last on screen, by browser and address, with what it learns in `learning-v1.json` beside that file. A page is forgotten once its tab is closed, at most 2,000 are kept, and **Clear Tab Scout History** removes them. The addresses of tabs a command closed stay in memory for `` `undo `` until Tab Scout quits.

When **Use Browser History** is enabled, imported URLs, titles, counts, and visit dates, and Chrome's icons, remain in memory and are never uploaded to Google. Disable the toggle, or a profile under **History Profiles**, to remove its results from the palette. To delete the original records, use the browser's own Clear History command; that does not clear independently stored Google Account activity. [Apple: Clear Safari history](https://support.apple.com/guide/safari/clear-your-browsing-history-sfri47acf5d6/mac)

When **Google Suggestions** is enabled, eligible typed search text is sent to `https://suggestqueries.google.com/complete/search?client=safari&q=...` before Enter. It is an undocumented, best-effort endpoint, not a supported or versioned Google developer API. Requests use an ephemeral session without cookies, credentials, referrer, or Safari's login session. They do not send local history, tab inventories, or accepted-choice records. Google can still observe the query and your network address. Obvious URLs, addresses, credential-like prefixes, empty input, and oversized text are excluded; this conservative filter is not a guarantee that arbitrary search text contains no sensitive information.

Predictions are generic rather than signed-in Google Account history or personalization. Google documents that signed-in predictions can use account activity; Tab Scout deliberately does not import cookies to reproduce that behavior. [Google: How autocomplete works](https://support.google.com/websearch/answer/7368877?hl=en)

Favicon lookup is a separate network request from Tab Scout to an HTTP(S) site's origin. It may fetch the origin homepage to discover an icon, then a same-origin icon URL or `/favicon.ico`. The current tab's path, query, and fragment are not sent as a homepage request. Cross-origin icons and redirects are rejected. Local/single-label hostnames, literal private IPv4 addresses, IPv6 addresses, and non-web URLs use a fallback; other domain names are not classified by their DNS result. No Google favicon endpoint or other third-party favicon service is used.

Favicon requests use an ephemeral session without cookies, credentials, or an HTTP cache; they do not share Safari's login session or send a tab-URL referrer. A contacted site can still observe the request and your network address.

The favicon cache lives at `~/Library/Caches/local.tabscout.app/Favicons-v1`. It stores PNGs with a maximum 64-pixel dimension for Retina displays and expiration/access timestamps under hashed origin filenames, not tab titles or full tab URLs. Cached data remains until it expires, is evicted, or is removed.

Safari's scripting inventory does not reliably identify private-browsing tabs. If Safari exposes a private-window tab, Tab Scout may list it and cache its site's favicon too. A successful action can also enter Tab Scout's local accepted-choice history, and opted-in suggestions can send typed text to Google. Do not treat Tab Scout, its local records, or its favicon cache as a private-browsing boundary. Disable suggestions and avoid using Tab Scout for private activity that must not be recorded.

Choosing a web search sends the query through Safari's configured provider, or Google in Chrome, as normal browsing does. Choosing a URL opens it in the browser you were using.

## Google Chrome

While Chrome is running, its tabs are listed with Safari's. Each browser is read separately and cached on its own, so a slow Chrome, or Chrome waiting for you to answer its Automation prompt, never delays Safari's tabs; Chrome's arrive a moment later. A browser that cannot be read is named in the footer, and the others still work.

- Picking a tab switches to it in its own browser, so Cmd+T, Enter can flip between a Safari tab and a Chrome tab. Window labels name the browser once tabs from both are listed.
- New tabs, addresses and searches open in the browser most recently in front. In Chrome, **New tab** opens Chrome's own new-tab page, and an empty Chrome new-tab page on screen is reused like Safari's Start Page.
- Searches in Chrome go to Google: Chrome has no scripting command for its own search engine.
- Incognito windows are never read, listed or used; a new tab opens in a normal window, which is made when none exists.
- Every Chrome profile's windows are included, and with **Use Browser History** on, every profile's history and icons too.
- **Search Page Text** reads Chrome pages only with View > Developer > Allow JavaScript from Apple Events turned on in Chrome. Without it, Chrome refuses, and Tab Scout stops asking until the option is turned on again.

The bridge is `Resources/ChromeBridge.js`, JavaScript for Automation compiled into the app. It needs no Chrome scripting dictionary to build, and takes the browser's bundle identifier, so other Chromium browsers that share Chrome's scripting terms could be added.

## Firefox And Zen

Firefox and the browsers built on it, such as Zen, offer other apps no scripting for tabs: nothing like Safari's and Chrome's dictionaries exists. Their tabs are therefore reached through Tab Scout's extension, `Resources/FirefoxExtension`, which answers the same commands as the Safari and Chrome scripts: list the tabs, say which is on screen, switch to one, open an address, a search or a new tab, close and reopen tabs. Everything in the palette works on top of that as it does for Chrome, with these differences:

- Until the extension is added and connected, Tab Scout leaves the browser alone: Cmd+T stays the browser's own, and its tabs are not asked for.
- Searches use the browser's own search engine, and **New tab** opens its own new-tab page. An empty new-tab page on screen is reused.
- The browser's own pages, such as `about:config`, are addresses there and not search text. Typing `about:` lists the pages the browser itself lists at `about:about`, the ones for settings first; more letters narrow them by name, then by title, so `about:pass` finds `about:logins`. A page already open is listed as its tab. Anything else beginning with `about:` opens as typed, such as `about:preferences#privacy` or `about:blank`. Firefox lets no extension open these pages, so Tab Scout hands the address to the browser the way macOS hands it a link clicked in another app: the page opens in a new tab of the window in front, also when the tab on screen is empty. The list is Firefox 159's; Zen has the same pages but for `about:crashes`.
- Firefox is one place in the palette, with its own color, pattern and symbol; running once per profile, it is asked about the copy in front. Zen is one place too, or one per space; see [Zen Spaces](#zen-spaces).
- `` `mute `` works for all of the browser's tabs. `` `group `` and `` `ungroup `` work in Zen, with its folders; see [Zen Folders](#zen-folders). Firefox's own tab groups are not handled.
- **Search Page Text** does not read Firefox or Zen pages: the extension asks for no access to sites.
- Private windows are never listed or used, also when the extension is allowed to run in them.
- The extension tells Tab Scout when the tab on screen or the set of tabs changes, so the browser's accessibility is never observed for that.

### Zen Spaces

Zen shows an extension only the tabs of the space in front, and tells it nothing about spaces. So the palette over Zen lists that space's tabs, with the essentials every space shows, and each space is a place of its own to swipe to, as a Chrome profile is.

- The spaces' names, order, emoji and theme colors come from `zen-sessions.jsonlz4`, the session file in Zen's profile folder, which Tab Scout can read with Full Disk Access. Without it, or with a single space, Zen is one place. Zen saves that file every few seconds, so a space made a moment ago appears a moment later.
- The space in front is the one holding the tabs Zen lists; when that settles nothing, as for an empty space, it is the one `prefs.js` names as last switched to.
- Switching presses the space's item in Zen's **Spaces** menu through the accessibility access the keyboard permission gives, as for Chrome's profiles. The menu is recognized by its layout, in any language. A space the menu does not list is reached with its **Next Space** and **Previous Space** commands. The palette then reads Zen's tabs again and lists the new space's.
- `` `move `` to another space closes the tab first and opens its page again in the other space, because the first space's tabs are out of reach once Zen has left it; if the page then fails to open, `` `undo `` brings the tab back. Option+Enter keeps the original. Moving to a space from another browser opens the page there after Zen has switched.
- Spaces named alike are numbered by their place. A space's look can be changed, and the space hidden from swiping, under **Settings > Profiles & Swipe**.

### Zen Folders

Zen has folders where other browsers have tab groups, so over Zen `` `group `` sorts tabs into folders. The tabs are picked and named as for Chrome (see [Chrome Grouping](#chrome-grouping)), out of the loose tabs of the space in front: not pinned, not an essential, not in a folder or a split view. Each topic becomes a folder at the end of that space's pinned tabs. Zen keeps folders among its pinned tabs, so the tabs in them become pinned.

`` `ungroup `` unpacks the folders `` `group `` made, as Zen's own **Unpack Folder** does, and unpins their tabs, so they are loose tabs again, in the order they had in the folders. A folder made by hand is never touched, also when it holds tabs `` `group `` once sorted. The extension remembers its folders by the ids Zen gives them, which Zen keeps across restarts, in its own storage. A folder of a space that is not in front stays until `` `ungroup `` runs in that space, and one deleted by hand is forgotten. A tab dragged into such a folder by hand is unpinned with the others.

Zen gives extensions no way to make a folder or to remove one. An extension can only add tabs to a folder that exists, rename it and take tabs out. So Zen's package of the extension, `ZenExtension.xpi`, carries `Resources/ZenExtension/folders.js`, a piece that runs inside Zen itself and asks Zen's own folder code. Zen loads such a piece only when both hold:

- `xpinstall.signatures.required` is `false`, as adding the extension to Zen needs anyway, since Mozilla signs no extension that carries such a piece;
- `extensions.experiments.enabled` is `true` in `about:config`. Zen reads it when the extension starts, so restart Zen after changing it, or turn the extension off and on.

With that setting on, any extension added from a file may carry such a piece, and a piece like that can do whatever Zen itself can, so add only extensions you trust. Tab Scout's does two things: it puts tabs, given by their ids, into a new folder with a given name, and it unpacks a folder given by its id. Without the setting everything else works as before; `` `group `` then opens the Setup page, whose Zen row says what is missing, and `` `ungroup `` says so in the footer. The row reads **Added; Cmd+T searches Zen's tabs, and `group sorts them into folders** once Zen has let the piece load.

Firefox's package does not carry the piece: release Firefox refuses to load a whole extension that has one.

**Adding it.** The Setup page lists **Firefox** and **Zen** when they are installed. Clicking **Add to Firefox** or **Add to Zen** writes `~/Library/Application Support/Mozilla/NativeMessagingHosts/local.tabscout.firefox.json`, which tells the browser where `TabScoutFirefoxHost` is (Firefox and Zen read the same folder), and then hands the packaged extension, `Tab Scout.app/Contents/Resources/FirefoxExtension.xpi` or for Zen `ZenExtension.xpi`, to the browser, which asks in its own window whether to add it. Nothing is added until you agree there. The step ticks itself off when the extension connects.

**Signatures.** Firefox adds for good only extensions Mozilla has signed, and Zen does the same until told otherwise:

- **Zen**: open `about:config`, set `xpinstall.signatures.required` to `false`, then click **Add to Zen**. Zen then asks whether to add the extension and keeps it across restarts. With the setting left on, it says the add-on could not be installed because it has not been verified.
- **Firefox**: release and beta builds ignore that setting and refuse the unsigned package the same way. Without a signature, **Add to Firefox** opens `about:debugging` and shows the package in Finder: click **Load Temporary Add-on…** and choose it. It works until Firefox quits and has to be loaded again after that.
- **Signed**: `bash sign-firefox.sh` has Mozilla sign the extension as a self-distributed add-on, which is free and not listed on addons.mozilla.org; Mozilla checks submissions automatically and may also review them, so it can take a while. It needs Node.js and the API credentials of an addons.mozilla.org account in `WEB_EXT_API_KEY` and `WEB_EXT_API_SECRET`. The signed package is saved as `Resources/FirefoxExtension.signed.xpi`, which `build.sh` puts into the app for as long as it holds the very files in `Resources/FirefoxExtension`. With it, **Add to Firefox** leads straight to Firefox's own question. Zen's package is never signed, because of the piece for [Zen Folders](#zen-folders) it carries, so Zen keeps needing its setting. Mozilla signs each version once: raise `version` in the extension's `manifest.json` and `FirefoxExtension.version` in `Sources/FirefoxLink.swift` together before signing a changed extension.

After an update of Tab Scout that changes the extension, the browser keeps the copy it has. The Setup page then says the added one is older: click **Add Again**.

**How it talks.** The extension asks for `tabs`, `nativeMessaging` and `search`, and declares that it passes browsing activity on, which the browser shows before adding it. It keeps a connection to the helper, which the browser starts for it and which connects to Tab Scout's socket, `~/Library/Application Support/TabScout/firefox.sock`, as Chrome's helper does to its own: only the helper may connect, and each end checks the other's code signature. The browser a helper was started by is the one whose tabs its extension has. `TabScoutFirefoxHost` is the same program as `TabScoutChromeHost` under another name.

## Commands

Typing `` ` `` first lists commands instead of tabs; the first word after it filters them by name, then the whole text by description. Each command names the browsers it works in, and only those of the browser the palette opened over are listed. Each row says what the command would do now, such as how many tabs it would close. Enter or Cmd+Enter runs the selected command. Commands are never sent to Google or remembered as searches.

| Command | What it does | Where |
|---|---|---|
| `move` | Opens the page of the tab on screen in another place, then closes the original. One row per place, the next place first; `move work` picks by name. Option+Enter keeps the original. | Both |
| `copy`, `copy link` | Copies the tab's address, or a Markdown link with its title. | Both |
| `dupes` | Closes the extra tabs of pages open more than once in this place. | Both |
| `sweep`, `sweep 14` | Closes this place's tabs not viewed for 7 days, or for the days typed. | Both |
| `undo` | Reopens the tabs the last command, or Command+W, closed. | Both |
| `history`, `history swift` | Opens every browser's history as one list of days, searching for the words typed. | Every browser |
| `group`, `ungroup` | Sorts the front window's loose tabs into named groups, or takes its tabs out of their groups. In Zen: sorts the loose tabs of the space in front into folders, or unpacks the folders it made. | Chrome, Zen |
| `mute` | Mutes the profile's tabs playing sound; with none playing, unmutes the ones it muted. | Chrome, Firefox, Zen |

**Moving.** A move opens the page again in the other place, so scroll position, form input and sign-in do not travel; web pages and files can move, a browser's own pages cannot. The page opens there before anything is closed, and the original is closed only while it is still at its position with its address, so a failure leaves the tab where it was. A Chrome profile is switched to through Chrome's Profiles menu, as a swipe does, and the page opens once the menu shows that profile in front. Places hidden from swiping in Settings are not offered.

**Closing.** `dupes` compares whole addresses, so two parts of one page count as two pages; of the tabs showing one page it keeps the one on screen, else the one viewed last. `sweep` goes by when a tab was last on screen. A tab opened since Tab Scout began noting tabs counts from its opening at the earliest, so a fresh tab of a page read long ago is not swept. A tab already open then goes by when its page was last read, and failing that by the day noting began, so right after an update `sweep` finds only tabs whose pages were read more than a week ago. A tab Tab Scout has no record of stays, and so does the tab on screen. Neither script interface tells pinned tabs from others, so a pinned tab that fits is closed too. Every close checks that the tab is still at its position with its address; one that moved or navigated stays open, and the footer says how many did. One command closes at most 200 tabs.

**Reopening.** `undo` reopens the last batch in background tabs at the end of the windows they were in, or of the front window when theirs is gone, without bringing the browser forward. It reopens addresses, not the pages' state, and remembers the last 20 batches until Tab Scout quits.

After `dupes`, `sweep`, `undo`, `ungroup` and `mute` the palette stays open, lists the tabs again and says in its footer what was done, until something is typed.

**History.** `history` needs **Use Browser History** on; with it off, the row says so and Enter opens that page of Settings. It reads every Safari, Chrome, Firefox and Zen profile that is not turned off under **Settings › Browser History**, off the main thread. The pages of each profile are remembered while Tab Scout runs, a few megabytes for a long history, so the panel lists what it read last the moment it opens and then reads again only the profiles whose history file, or the journal beside it, has another date or size than when it was read: the browsers not in use cost nothing, and the one in use is read behind the list, which is redrawn only if something differs. A list not yet touched then goes to the new first page; a selection made meanwhile stays on its page. Typing `` `h `` already sets the reading off, at most every five seconds, so the first opening after launch has most of it done by the time Enter is pressed. The remembered pages are let go when macOS reports that memory is short, and a profile read only in part is never remembered. Zen's session file, which names its spaces, runs to megabytes and is kept until Zen saves it again; for naming a space's pages one read in the last five minutes will do. The log's `timing` category says how long each step took: `history remembered`, `history timeline` (a reading that changed the list), `history unchanged`, `history warmed` and `history listed` (drawing the list). It lists the last half year, up to 200,000 visits a profile, as one entry per page and day: the time is that day's last visit, and the count is that day's visits. A page visited in two browsers on one day is one entry that names both. Pages a redirect only passed through are left out, as each browser's own history leaves them out: Safari notes where such a page led, Chrome marks the visit a chain of redirects ends on, and Firefox hides them itself. Frames and downloads are left out as they are for ranking. Days begin at midnight where the Mac is.

The search field searches titles and addresses for every word typed, ignoring case and accents, and the words found are picked out in the titles. The calendar on the left has a square per day, a week per row, this week on top; a square is stronger the more of the listed pages were visited that day, by which quarter of the days with pages it falls in, so while searching, the days a page was visited on stand out. A ring marks the day the list is at: the selected page's day after a key or a click, and while the list is scrolled, the day whose heading is on top, gliding from day to day as they pass (it jumps with Reduce Motion on). A selection that scrolls out of view comes back in at the edge it left by, so the footer and Enter are always about a page in sight and the arrow keys carry on from there. A bar beside the weeks shows which ones the list has in view, and a click or a drag over the days goes to one. Each day's heading stays at the top of the list while its pages scroll by, and the footer always says the day, time and browser profile of the selected page. Tab keeps the list to one browser at a time. A browser with more than one profile that has history shows them in a row under its chip, as Zen shows its spaces, and Option+Tab, or a click, keeps the list to one of them, then the next, then all of the browser's again; a click on the chosen profile or on the browser's chip lets go of it too. Pressed while every browser is listed, Option+Tab goes straight to where the palette was opened: that browser's profile or space in front, or the browser alone when its history is all one piece. The row of the browser in front begins with the profile in front. Chrome's Profiles menu says which that is; Safari and Firefox do not say, so it is taken to be the profile that last visited the page in the front tab, and failing that the one visited last. Zen's spaces stand in the row as profiles do, and the space in front is known, as it is for the places. Zen keeps one history for all its spaces and notes with each visit the container it was made in, not the space, so a space lists the pages visited in its container: a space without a container, or sharing one with another space, is not offered, and a page opened in a space under another container counts for the space that container belongs to. Zen has noted containers only since late 2026 (`userContextId` in `moz_historyvisits`), so a space's pages begin there, and earlier ones are listed under Zen alone. The spaces and their containers come from the session file beside the history, `zen-sessions.jsonlz4`; the `zen_workspaces` table in the history file itself is a leftover and is not read. A page visited in a space names it in the footer, as "Zen – Work". A page's entry in one profile counts that profile's visits only. Option+Up and Option+Down, or Page Up and Page Down, go from day to day; Enter opens the page in the browser the palette is over, or switches to the tab that already shows it, and Command+Enter opens it in a new tab regardless; Escape, or Delete in an empty field, goes back to the tabs. No swipe changes place while history is open.

## Chrome Grouping

`` `group `` sorts the loose tabs of the front Chrome window into named tab groups. Pinned tabs, tabs already in a group and empty new-tab pages stay where they are. Apple's on-device model is given the numbered titles and sites of at most 50 tabs and answers with topics, checked like `?` answers: made-up numbers and tabs it placed twice are ignored, and a topic needs two tabs. Greedy sampling makes the same tabs group the same way each time. Without Apple Intelligence, or when the model fails or finds nothing, tabs about the same ticket, pull request, Google document or repository are grouped, then tabs of the same site.

Safari has no such command: its scripting dictionary, its web extension API and its Shortcuts actions offer no way to make tab groups, and doing it through Safari's menus would flash them on screen. Safari's own **Organize Tabs** setting groups tabs with Apple Intelligence.

`` `ungroup `` takes every grouped tab of the front Chrome window out of its group and leaves the tabs where they are. `` `mute `` mutes the tabs playing sound in the profile of the front window. Run again with nothing playing, it unmutes the tabs it muted itself; a tab muted by hand in Chrome stays muted.

Chrome lets only extensions make tab groups or mute tabs, so these commands go through Tab Scout's extension:

1. Click **Add to Chrome** on the Setup page of Settings, which also opens when `` `group `` runs before the extension is added. Tab Scout installs `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.tabscout.chrome.json`, which lets Chrome start `TabScoutChromeHost` for the extension `dofcmbpicogclehjjkobakjbghefaglp` only.
2. Tab Scout reveals `Tab Scout.app/Contents/Resources/ChromeExtension` in Finder and opens Chrome's Extensions page. Turn on **Developer mode**, then drag the folder onto the page or click **Load unpacked** and choose it. The step ticks itself off and the setup window comes back once the extension connects. To group tabs in another Chrome profile, click **Add to Profile** and repeat in that profile.

Chrome installs extensions only from the Chrome Web Store or by hand in Developer mode, and since Chrome 137 it ignores `--load-extension`, so Tab Scout cannot add the extension itself. An extension that has connected once counts as added while Chrome is closed.

After an update of Tab Scout that changes the extension, Chrome keeps running the copy it loaded. A command the loaded copy does not know says so in the footer: click the reload arrow on the extension's card at `chrome://extensions`, in each profile that has it, or restart Chrome.

The extension asks for `tabs`, `tabGroups`, `nativeMessaging` and `alarms`. It keeps a connection to the helper, which Chrome keeps running alongside it. The helper connects to Tab Scout's socket, `~/Library/Application Support/TabScout/chrome.sock` (only your user can open it), and tries again every second while Tab Scout is not running. Each side checks the other's designated code requirement, so another program cannot pose as either. When Tab Scout is rebuilt with another signature, it turns the old helper away; the helper quits and the extension starts the new one. For `group`, Tab Scout asks every connected profile for the front window's tabs. Only the profile that has the window answers, and that profile makes the groups. Chrome assigns their colors. Tab Scout logs connections under the `chrome` category of `local.tabscout.app` in Console.

## Tests

```sh
bash test.sh
```

The automated suites cover search ranking and normalization, destination parsing, bridge response decoding and timeouts, shortcut decisions, tab-cache freshness and refresh races, and favicon URL selection, network/cache policy, persistence, and eviction. Suggestions checks cover query privacy filters, response validation, debounce, coalescing, cancellation, cache expiration/eviction, offline fallback, and main-thread delivery. Synthetic SQLite fixtures exercise Safari history reads, bounds, denied/unsupported databases, search extraction, local persistence, clearing, merging, and recency/frequency ranking.

Rendering and navigation checks verify fixed row geometry, untinted website icons, section headers, selection retention, and protection against late icons landing on reused rows. A benchmark exercises indexed search over 1,000 fixture tabs and repeated warm cache openings without additional Safari reads.

Favicon and Google network tests use injected responses rather than contacting live sites. History tests never read the developer's or CI user's Safari history. The script also compiles the Safari AppleScript, tests snapshot assembly against fixtures without controlling Safari, and validates the app's property lists.

Commands are covered by their rows and arguments, by which tabs each place lists, by duplicate and unviewed tab selection, and by closing and reopening tabs through Chrome's script against a stand-in. Safari's close and reopen are compiled and their helpers checked, but run against Safari only in the manual tests.

The Firefox extension's decisions are checked without a browser, and the app's end of its link against stand-in extensions. Zen's session file, which space is in front, the spaces as places and the use of its Spaces menu are checked against fixtures. `/usr/bin/python3 Tests/FirefoxLive/run.py` is the one check that uses a real browser, and is not part of `test.sh`: it starts a hidden second copy of Firefox, or of Zen with `"/Applications/Zen Browser.app"` as its argument, on a throwaway profile, loads the extension as a temporary add-on, and runs every command against pages served from this Mac. In Zen it loads Zen's package with `extensions.experiments.enabled` on, makes a folder, unpacks it, and checks that a folder made by hand is still there. It puts the helper's file back as it was afterwards.

GitHub Actions runs the tests and builds/signature-verifies the app on macOS. CI does not launch Safari, request permissions, or prove physical keyboard-hook behavior.

For visual testing without Safari access or permission requests:

```sh
open -n "../Tab Scout.app" --args --preview
```

Preview takes keyboard focus. To check the layout without that, render the preview palette to an image from an invisible window:

```sh
"$PWD/.build/native-output/Tab Scout.app/Contents/MacOS/TabScout" --preview --snapshot /tmp/tab-scout.png
```

Add `--query` with text to type, and `--browser chrome` or `--browser safari` to open the palette over that browser, for example `--browser chrome --query '`'` for Chrome's commands. `--sweep` lists tabs last seen from minutes to months ago, and `--open` presses Enter on the row, so `--sweep --query '`sweep' --open` shows the sweep dial; `--keys left,down,space` then presses those keys in it, and `--drag` drags on the palette as it does on Settings. `--query '`history' --open` shows the history panel with a made-up half year in three browsers; `--type swift` then searches it, `--keys` also takes `tab` for the next browser, `profile` for what Option+Tab does and `day` for the day before, Chrome has the profiles `--profiles` names and Zen the spaces `--spaces` names, with pages for the last weeks only as in a real Zen, `--busy 8` makes that history eight times as long, and `--scroll 600` scrolls the list that many points as fingers would.

`--preview --settings` opens Settings instead, on Setup with `--setup`, and `--edit 1` opens the second place's look. With `--snapshot` it saves a picture of that window, which is on screen for a moment, and quits. `--drag "480,683>400,640;347,748"` first presses at each point, counted from the window's top left, and drags to the second where there is one, so the picture shows the page after it was used. A place's look can be given for the run alone, as in `-PlaceColors '{safari = "#14B8A6,#6E63FF";}'`.

`--preview --drag-guide` opens the keyboard permission's list in System Settings with the drag panel below it; it never closes by itself, and nothing should be dropped into the list from a preview build.

Quit preview before launching the normal app. Core live behavior, permissions, rendering, and cold/warm performance checks are documented in [Tests/MANUAL_TESTS.md](../Tests/MANUAL_TESTS.md). The suggestions/history acceptance checklist is in [docs/MANUAL_QA.md](MANUAL_QA.md).

## Limitations

- Only tabs the browsers expose in open windows can be searched. Inactive Tab Groups and profiles are not a complete searchable inventory; activate the relevant group first.
- Tab inventory timing depends on Safari responsiveness and session size. Cached results improve repeated opens; a cold start still needs a Safari read.
- Authenticated-only, cross-origin, unsupported, or unavailable icons fall back to the system icon.
- Google suggestions may be unavailable or change format without notice. They are not Apple's separate Safari Suggestions and do not reproduce signed-in Google predictions.
- Safari history access uses a private database schema and supports only the main database. Separate profile history and private-browsing isolation are not guaranteed.
- `move` opens a page again in the other place rather than transferring the tab, and `undo` reopens addresses. Neither keeps what was typed into a page.
- `dupes` and `sweep` cannot tell pinned tabs from others.
- Local ad-hoc builds are intended for the machine that built them. Distribution, notarization, and App Store packaging are not provided.

## Remove

Use **Clear Tab Scout History**, disable **Start at Login**, quit Tab Scout, and remove the app. Remove its device-control / Accessibility, Automation, and optional Full Disk Access entries in System Settings if desired. In-memory tab snapshots, Google predictions, and imported Safari history are discarded on quit. Remove `~/Library/Caches/local.tabscout.app/Favicons-v1` to clear the persistent favicon cache and `~/Library/Application Support/TabScout/History` to remove any remaining local history files. To remove Chrome grouping, remove the Tab Scout extension on Chrome's Extensions page and delete `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.tabscout.chrome.json`. For Firefox and Zen, remove Tab Scout under Add-ons and Themes in each and delete `~/Library/Application Support/Mozilla/NativeMessagingHosts/local.tabscout.firefox.json`.
