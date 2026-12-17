# Zinc

Zinc is an Android browser built on Chromium that runs **Chrome desktop
extensions** from the Chrome Web Store, with a phone toolbar designed around
them:

- **The address bar sits at the bottom** by default, on the New Tab page too
  (it can still be moved to the top in Settings > Address bar).
- **Up to 4 fully customizable buttons** share the bar with the address box.
  You choose how many there are, which side of the address box each one is on,
  and the function each one performs.
- **Every button can be pinned to any basic browser function**: back, forward,
  reload/stop, home, new tab, new Incognito tab, tab switcher, close tab,
  recent tabs, share, bookmark this page, find in page, desktop site,
  translate, reading mode, print, add to home screen, site information, copy
  link, bookmarks, history, downloads, delete last 15 minutes, settings, the
  extensions menu, manage extensions, and the Chrome Web Store.
- **Pinned extensions sit between the right-hand buttons and the ⋮ menu.** Pin
  an extension from the puzzle menu with one tap, unpin it by long-pressing
  its icon, drag icons to reorder them. Extensions that do not fit stay in the
  puzzle menu instead of squeezing the address box.
- **Listed next to your default browser** when another app offers a choice
  of apps to open a link, such as a GitHub artifact to download, and it can be
  your default browser.
- **Settings > Performance** has a switch for each startup and new tab
  speed-up.

![Zinc toolbar layout: button, address box, button, pinned extensions, puzzle button, menu](docs/images/toolbar-layout.svg)

## How Zinc is made

Like other Chromium-based browsers (Bromite, Cromite, Vanadium), Zinc is not a
copy of Chromium's 30 GB source tree. It is a small set of changes applied on
top of one pinned Chromium release:

| Path | What it is |
| --- | --- |
| `CHROMIUM_VERSION` | The Chromium release Zinc is based on (currently `157.0.8103.25`). |
| `overlay/` | New files, copied into the Chromium tree at the same paths. Most Zinc code lives here. |
| `patches/` | Changes to existing Chromium files, applied in the order of `patches/series`. |
| `args/` | GN build configurations (release arm64, release x64, developer). |
| `scripts/` | Fetch Chromium, apply Zinc, build, refresh patches, verify patches. |
| `standalone/` | Gradle build that unit-tests the toolbar model and the performance switches without a Chromium checkout. |
| `tools/` | Icon generator and the consistency checker used by CI. |

The patches:

1. **Branding**: the app is called Zinc and has its own launcher icon. The
   package name is `app.zinc.browser`, so it installs next to Chrome.
2. **Phone UI in a desktop-Android build**: Zinc is built with
   `is_desktop_android = true`, the configuration in which upstream Chromium
   compiles and tests its Android extensions platform (`chrome://extensions`,
   Web Store installs, extension popups, permissions). This patch keeps the
   desktop-only UI defaults (WebUI NTP and theming, side panel) off so phones
   keep the phone UI.
3. **Chrome Web Store desktop site**: the store only offers "Add to Chrome" to
   desktop browsers, so Zinc always requests its desktop site.
4. **Bottom address bar by default.**
5. **Customizable phone toolbar with pinned extensions**: the phone toolbar
   gets the Zinc buttons and hosts the extensions toolbar (upstream only shows
   it on the tablet toolbar).
6. **Settings > Toolbar**, where all of the above is configured.
7. **Extension install dialog with overlays on screen**: the dialog ignores
   taps while another app draws over the screen (a protection against
   tapjacking), so Zinc hides other apps' overlays while it is open and says
   why when a tap is still ignored.
8. **No browser sign-in**: signing in to the browser needs Google's account
   manager, which only Google Chrome has. Zinc turns browser sign-in off
   instead of crashing, and Google websites use their regular web sign-in.
9. **Web Store desktop site for links too**: links to the store, and the
   store's own page changes, also get its desktop site, which offers *Add to
   Chrome*. The mobile site offers *Add to desktop*, which sends the extension
   to a computer instead.
10. **Extension badges in the system font** instead of a serif font.
11. **"Pin to toolbar" in the extensions menu**: only the row changes the
    setting and the switch just shows it, as in later Chromium.
12. **Swipe to a new tab**: swiping left on the address bar of the last tab
    slides in a new tab from the right, the way swiping switches tabs
    (swiping sideways elsewhere switches tabs, as before).
13. **Three rows of shortcuts on the New Tab page**: the most visited tiles
    form a grid of up to 3 rows of 4 on phones, instead of one row that
    scrolls sideways.
14. **Address bar at the bottom on the New Tab page**: upstream moves the
    address bar to the top on the New Tab page, where the page's search box
    stands in for it. Zinc keeps it at the bottom, as on every other page,
    unless you put it at the top; the search box stays in the page. A start
    that shows a New Tab page also no longer waits for the page before
    showing Zinc: upstream waits only so that the address bar does not jump,
    and the wait made such starts take about twice as long.
15. **In other apps' *Open with* lists**: when a default browser is set,
    Android leaves every other browser out of the list that an app such as
    GitHub's shows for a link, so Zinc was missing next to Chrome. Zinc now
    also takes web links, of any type, through a second entry that Android
    does not count as a browser and never opens a link with by itself. Zinc
    turns the entry off while it is the default browser, as Android then
    lists Zinc anyway.
16. **Settings > Performance**: switches for three startup and new tab
    features that Chromium has but leaves off (*Faster startup*, *Lighter
    tab restore*, *Connect early*) and for the options of patches 18 and 19,
    and a button that restarts Zinc to apply them.
17. **Connect early that works**: Chromium's experiment to start connecting
    to a site while its tab opens passed only the URL's scheme, such as
    `https`, so it never connected.
18. **Open to a new tab** when Zinc starts from the home screen (off by
    default).
19. **Discover feed off by default**: its articles need Google services that
    Zinc cannot use.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the pieces fit
together.

## Building

You need a Linux x86-64 machine with about 100 GB of free disk, 16 GB of RAM
(32 GB recommended) and
[depot_tools](https://commondatastorage.googleapis.com/chrome-infra-docs/flat/depot_tools/docs/html/depot_tools_tutorial.html#_setting_up)
on your `PATH`. Then:

```sh
scripts/fetch_chromium.sh      # Chromium 157.0.8103.25 + Android deps, once
scripts/apply_patches.sh       # copy overlay/, apply patches/
scripts/build.sh               # -> dist/Zinc-<version>-zinc_release_arm64.apk
adb install -r dist/Zinc-*.apk
```

No suitable machine? The *Build APK* workflow builds the APK on GitHub's
free runners in about a day (Actions tab > *Build APK* > *Run workflow*).

Full instructions, build variants, signing and how to change Zinc are in
[docs/BUILDING.md](docs/BUILDING.md).

## Using Zinc

**Customize the toolbar**: Settings > Toolbar.

- *Number of buttons*: 0 to 4.
- *Buttons left of the address bar*: how many of them sit before the address
  box; the rest sit after it.
- Tap a button row to change its function, move it to the other side of the
  address bar, move it one step left or right, or remove it. Picking a
  function that another button already has swaps the two buttons.
- *Reset toolbar* restores the default: Back on the left, tab switcher on the
  right.

Long-pressing a toolbar button shows its name; some buttons have shortcuts:
Back and Forward show the navigation history, Reload does a hard reload,
Home opens the homepage in a new tab, and the tab switcher shows its tab menu.

**Switch tabs**: swipe sideways on the address bar to go to the previous or
next tab. On the last tab, swiping left slides in a new tab (in Incognito, a
new Incognito tab); if you let go early, it slides back out, as a tab would.

**New Tab page shortcuts**: up to 12 most visited sites and pinned shortcuts
in 3 rows of 4 (11 and *Add shortcut* while you can still pin more). Long-press
a shortcut to pin, edit or remove it; drag pinned shortcuts to reorder them.

**Open links and downloads from other apps**: when an app shows a list of
apps to open a link with, such as the GitHub app for an Actions artifact,
Zinc is in it next to your default browser, also for a download link. Apps
that open links without asking use the default browser: to open those in
Zinc, make it your default browser in Settings > *Default browser*, which
opens Android's default apps settings. After you change the default
browser, open Zinc once so that it updates its place in these lists. GitHub
only lets signed-in users download artifacts, so sign in to github.com in
Zinc first.

**Make Zinc open faster**: Settings > *Performance*. Changes apply after
*Restart Zinc* at the bottom of the page (tabs reopen, Incognito tabs close),
except the Discover feed switch, which applies at once.

- *Faster startup* (on): sets up tools you use less often, like Find in page
  and reading mode, after your page shows instead of before.
- *Lighter tab restore* (on): Zinc does less work for each tab it reopens when
  it starts.
- *Open to a new tab* (off): when Zinc starts from the home screen, it shows a
  new tab instead of loading the last page again. Your tabs stay open in the
  tab switcher. Switching back to Zinc while it is still running keeps the
  current tab.
- *Connect early* (on): new tabs start connecting to their site while the tab
  opens, if Settings > Privacy and security > *Preload pages* allows it.
- *Discover feed* (off): article suggestions on the New Tab page. They need
  Google services that Zinc cannot use, and new tabs open faster without them.

**Install extensions**: open the [Chrome Web Store](https://chromewebstore.google.com)
(also from the extensions menu: *Open Chrome Web Store* or *Discover more
extensions*), tap *Add to Chrome*, then *Add extension*. The store also shows
a "Switch to Chrome?" banner (or one about Gemini in Chrome), as it does in
every Chromium-based browser; installing works anyway. On a narrow screen the
banner can cover *Add to Chrome*: close the banner first. Manage extensions
with *Manage extensions* in the extensions menu or at `chrome://extensions`.
If Zinc says that another app is showing on top of it, close that app's
floating window (a chat bubble, a screen filter, a picture-in-picture video)
and tap again. If the store ever offers *Add to desktop* instead of
*Add to Chrome*, reload the page.

**Pin and unpin extensions**: open the extensions menu with the puzzle button
next to ⋮ (or with ⋮ > *Open extensions menu*), tap the pin button next to an
extension and choose *Pin to toolbar* or *Unpin from toolbar*. New extensions
are pinned when you install them. Long-pressing an extension's icon on the
toolbar opens the same choices. Drag pinned icons to reorder them. *Pin to
toolbar* at the bottom of the extensions menu (or Settings > Toolbar > *Show
Extensions button*) shows or hides the puzzle button itself; the menu stays
reachable from ⋮ > *Open extensions menu*.

## Status

What has been verified:

- The overlay and all patches apply cleanly to Chromium `157.0.8103.25`
  (`scripts/verify_patches.sh`, also run in CI), every source file,
  string and resource the patches reference exists, and every XML file Zinc
  adds or patches, string files and the manifest included, is well-formed
  (`tools/check_zinc_tree.py`).
- The toolbar model (button layout rules, persistence format, width planning)
  and the way Settings > Performance merges its features into the command
  line are covered by unit tests that run without Chromium
  (`gradle -p standalone test`).
- All new and patched Java files parse with `javac`.
- The *Build APK* workflow builds the arm64 APK (and an x86-64 one).
- On Android emulators with 411dp, 360dp and 320dp wide screens (the *Device
  test* workflow, on the x86-64 build): the first run; following a link to
  the Chrome Web Store opens its desktop page with *Add to Chrome*;
  installing an extension from it; switching the extensions menu's *Pin
  to toolbar* off and on (with the switch, with the row, from the app menu,
  and twice in quick succession) without a crash; swiping left on the
  address bar of the last tab opens a new tab, and swiping sideways then only
  switches tabs; and the New Tab page keeps the address bar at the bottom and
  shows its shortcuts in rows of 4, at most 3.
- Also on those emulators, with Chrome as the default browser: other apps'
  *Open with* lists show Zinc once for a web link and for a download link
  typed `application/zip`, a link still opens in Chrome, and picking Zinc
  opens the link in Zinc. With Zinc as the default browser, Android lists
  Zinc once and links open in it; handing the default back to Chrome brings
  the entry back.
- Settings > Performance shows its defaults, and *Open to a new tab* and
  *Restart Zinc* work. Starting from the home screen took a median of 0.9 to
  1.6 s to the first frame on the three emulators, both when restoring the
  last page and with *Open to a new tab* on. Before Zinc stopped waiting for
  the New Tab page, starts with *Open to a new tab* on took 2.9 to 4.1 s.

Testing on devices has only just started, so please report problems. Known
gaps:

- Zinc's own strings are English only.
- You cannot sign in to the browser itself (sync, the account button), because
  that needs Google's account manager, which only Google Chrome has. Signing
  in to Google websites in the page works as usual.
- Tablets keep Chromium's tablet toolbar, which already shows extensions; the
  customizable buttons are for the phone toolbar.
- Pinned extensions only get the room the address box can spare (it keeps at
  least 144dp). With the two default buttons, a 411dp wide phone fits the
  puzzle button and one extension icon, a 360dp one only the puzzle button,
  and screens narrower than about 336dp not even that; the extensions menu is
  then in ⋮ > *Open extensions menu*. Fewer customizable buttons leave more
  room.
- Some of Chromium's own texts still say Chrome or Chromium, for example
  "Welcome to Chrome" on the first-run screen.
- Extension support is upstream Chromium's desktop-Android implementation and
  inherits its limits. APIs that need a side panel are unavailable because Zinc
  turns the side panel off on phones.
- Some upstream unit tests assume the stock toolbar (address bar on top, stock
  home and tab switcher buttons) and need updating.

## License

Zinc's own code is under the BSD-style license in [LICENSE](LICENSE), like
Chromium. See [NOTICE.md](NOTICE.md) for third-party notices. Zinc is not
affiliated with Google.
