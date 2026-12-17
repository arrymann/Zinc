# How Zinc works

Zinc changes three things in Chromium for Android: it compiles in the
desktop extensions platform, it makes the phone toolbar customizable and puts
it at the bottom, and it shows pinned extensions in that toolbar. This page
explains each part and where its code lives.

## Desktop extensions on a phone

Chromium has been porting its extensions system to Android for "desktop
Android" devices. In the pinned release (M157) the port is far along: the
extensions service, `chrome://extensions`, Web Store installs, extension
popups, the extensions (puzzle) menu, pinning, context menus and keyboard
shortcuts all exist. They are compiled when `enable_extensions_core` is true,
which `is_desktop_android = true` turns on through
`enable_desktop_android_extensions` (`extensions/buildflags/buildflags.gni`).

Zinc builds with `is_desktop_android = true` (see `args/`) rather than
flipping the lower-level flag alone, because that is the configuration
upstream builds and tests. Two things keep it a phone browser:

- Whether a device *is* a desktop is decided at runtime:
  `DeviceInfo.isDesktop()` requires the `android.hardware.type.pc` system
  feature, so phones still get the phone toolbar, layouts and behaviour.
- Patch `0002` defaults the features that the build flag enables for desktop
  UI (WebUI NTP, WebUI theming, the side panel) back to off.

The remaining runtime gates are already satisfied on phones:
`ExtensionUi.isEnabled()` returns true whenever the extensions backend is
compiled, and `ChromeTabbedActivity` creates a `ChromeAndroidTask` on every
device, which the extensions toolbar needs.

The Chrome Web Store decides whether to offer "Add to Chrome" from the user
agent, so patch `0003` makes `DesktopSiteUtils.shouldOverrideDesktopSite()`
request the desktop site for `chromewebstore.google.com` (and the legacy
`chrome.google.com/webstore`). That method only decides the user agent of
navigations that the browser starts (typed URLs, bookmarks, menus); for those
that pages start, such as links and the store's own page changes, patch `0009`
does the same in `RequestDesktopSiteWebContentsObserverAndroid`. The store's
mobile site would offer *Add to desktop*, which sends the extension to a
computer through the user's Google account.

Installs are confirmed in upstream's extension install dialog, which ignores
every tap while a window of another app covers part of the screen (a
tapjacking protection). An overlay that is always on screen, such as a chat
head, a screen filter or a ring drawn around the camera, would make extensions
impossible to install, so patch `0007` hides other apps' overlay windows while
the dialog is open (`Window.setHideOverlayWindows()`, Android 12 and later;
the manifest gains the normal `HIDE_OVERLAY_WINDOWS` permission) and shows a
message when a tap is still ignored, for example because of a
picture-in-picture window.

## The toolbar

![Toolbar layout](images/toolbar-layout.svg)

The phone toolbar (`ToolbarPhone`, layout `toolbar_phone.xml`) is the same
view whether the address bar is at the top or the bottom;
`ToolbarPositionController` moves the whole control container. Patch `0004`
changes the default position to the bottom, both in Java
(`AddressBarPreference.DEFAULT_POSITION_AND_SOURCE`) and in the native
local-state pref `omnibox.is_in_bottom_position`.

Patch `0005` adds three views to `toolbar_phone.xml`:

```
ToolbarPhone (FrameLayout)
├── zinc_start_buttons        LinearLayout, gravity start   ← START buttons
├── location_bar              the address box
└── toolbar_buttons           LinearLayout, gravity end
    ├── (stock tab switcher, hidden)
    ├── zinc_end_buttons      LinearLayout                  ← END buttons
    ├── extensions_toolbar_container_stub                   ← pinned extensions + puzzle
    └── menu_button                                         ← ⋮
```

`ToolbarPhone` lays out the address box between whatever is on its left and
right. Zinc adds the start buttons' width to the left bound
(`getBoundsAfterAccountingForLeftButton()`); the end buttons and extensions
are inside `toolbar_buttons`, whose width already forms the right bound. The
stock home button, tab switcher and adaptive "shortcut" button are hidden
because the customizable buttons replace them (`ZINC_REPLACES_STOCK_BUTTONS`).

Other `ToolbarPhone` details handled by the patch:

- **URL focus**: the start buttons hide with the other toolbar buttons and all
  Zinc views fade in both the legacy animator and the transition-based
  animation path.
- **Texture capture**: the compositor draws a bitmap of the toolbar while
  scrolling and in the tab switcher (`drawWithoutBackground()`); the Zinc
  buttons and extensions are drawn into it.
- **Theme**: tint, incognito ripple and the incognito tab count follow the
  toolbar like the stock buttons do.

### Customizable buttons

All Zinc toolbar code is in the overlay package
`org.chromium.chrome.browser.toolbar.zinc`
(`overlay/chrome/browser/ui/android/toolbar/java/src/...`):

| Class | Role |
| --- | --- |
| `core.ZincAction` | Every pinnable browser function, grouped in categories. Pure Java. |
| `core.ZincToolbarConfig` | The layout: up to 4 buttons, each an action and a side. Immutable; all edits (count, side, move, swap) keep it valid. Pure Java. |
| `core.ZincToolbarWidthPlanner` | How much width pinned extensions may take. Pure Java. |
| `ZincToolbarPrefs` | Stores the config in SharedPreferences (key `Chrome.Zinc.ToolbarConfig`) and notifies observers. |
| `ZincToolbarButtonsCoordinator` | Creates the buttons in the two containers, keeps icons and enabled state in sync with the current tab, forwards clicks. |
| `ZincActionResources` | Icon, label and view id for each action. |
| `settings.*` | Settings > Toolbar: preview, button count, side split, per-button editing, extensions button switch. |

The config is stored as a versioned string, for example
`v1:back@start,tab_switcher@end`. Parsing is lenient: unknown actions,
duplicates and extra buttons are dropped, and anything unreadable falls back
to the default, so a bad value can never break the toolbar. Storing it in
SharedPreferences (not the profile's PrefService) lets the buttons be created
when the toolbar is inflated, before native code is loaded, so the stock
buttons never flash at startup.

`ZincToolbarButtonsCoordinator` is created by `ToolbarPhone` on inflation and
becomes interactive when `ToolbarManager.initializeWithNative()` calls
`initializeWithNative()` with the current-tab supplier and a
`ZincToolbarActionHandler` (in `chrome/android`, overlay). It observes the
current tab to update Back/Forward enabled state, Reload ↔ Stop and the
desktop-site toggle, and `ToolbarPhone.updateBookmarkButton()` updates the
bookmark star. Config changes from Settings arrive through
`ZincToolbarPrefs` and rebuild the buttons immediately.

`ZincToolbarActionHandler` runs each function the same way the app menu does:
it calls `AppMenuDelegate.onOptionsItemSelected()` with the menu item id
(`R.id.share_menu_id`, `R.id.find_in_page_id`, ...), so a button behaves
exactly like the menu item, including policies, incognito handling and
metrics. Back, Forward, Reload, Home and the tab switcher use the same
controllers as the stock buttons. Long presses: Back and Forward show the
navigation history popup, Reload does a hard reload, Home opens the homepage
in a new tab, and the tab switcher shows its tab menu.

### Pinned extensions

Upstream's `ExtensionsToolbarCoordinator` (pinned action list, request-access
button, puzzle menu with pin toggles, context menus with Pin/Unpin, drag to
reorder) is only attached to the tablet toolbar. Patch `0005`:

- adds `extensions_toolbar_container_stub` to `toolbar_phone.xml` between the
  end buttons and the app menu;
- makes `ToolbarManager` pass the toolbar layout as a plain `ViewGroup` instead
  of casting it to `ToolbarTablet`, so the coordinator is created for phones;
- implements `ToolbarPhone.setExtensionsToolbarCoordinator()`.

Phones are narrow, so `ToolbarPhone.onMeasure()` gives the extensions only the
width that is left after the customizable buttons, the menu and a minimum
address box width (`zinc_min_location_bar_width`, 144 dp, or 35% of the bar on
wide screens). That budget is offered to the extension width consumers in the
same priority order as on tablets: the popped-out action, the puzzle button,
the request-access button, then as many pinned actions as fit. The rest stay
reachable from the puzzle menu. Whether the puzzle button is always visible is
the upstream `extensions.pin_extensions_menu_button` pref (default on), which
Settings > Toolbar exposes as *Show Extensions button*.

Extension icons and their badges are drawn by upstream's
`IconWithBadgeImageSource` in C++. On Android it asked for a font with an
empty family name, which Android's Skia font manager does not have, so badges
fell back to a serif font; patch `0010` asks for `sans-serif`, the family of
the system's default typeface.

### Swiping to a new tab

Swiping the toolbar sideways is upstream's `ToolbarSwipeLayout`, which slides
the neighboring tab in once the swipe passes a commit distance (90 dp, or a
third of the screen if less) and slides it back out otherwise. On the last tab
there is no next tab, so a swipe towards it (to the left; to the right in RTL
layouts) only bounced back. Patch `0012` makes `prepareSwipeTabAnimation()`
put a stand-in for a new tab where the next tab would be: a `LayoutTab`
without a tab id, which the scene layer draws without content, so the
layout's background shows through it (`getBackgroundColor()` returns the New
Tab page's while there is a stand-in), under the current tab's toolbar
without its address, which is how the toolbar of any tab that slides in is
drawn. The stand-in slides like a tab. If the swipe commits to it, it slides
all the way in, and `doneHiding()` calls the new-tab opener that
`LayoutManagerChrome` sets before the regular layout comes back. The opener
commits pending tab closures and opens a New Tab page in the current tab
model, as the app menu's *New tab* does, with `LayoutManagerChrome`'s
animations off for the call so that upstream's new tab animation does not
play after the slide. The tab is created and selected synchronously, so the
regular layout shows it right away; if none opens (the activity is
finishing), the tab the swipe started from shows again.

## The New Tab page

Upstream's most visited tiles (`MostVisitedTilesLayout`, a `LinearLayout` in a
`HorizontalScrollView`) are one row of up to 8 tiles that scrolls sideways.
Patch `0013` turns them into a grid on phones (tablets keep the row):

- `MostVisitedTilesLayout` measures and lays out its children itself, as 4
  equal columns and up to 3 rows filling the width its scroll view offers, so
  nothing scrolls (`zinc_mvt_grid_row_spacing` between rows; columns mirrored
  in RTL). The divider between pinned and other tiles gets no room in a grid.
- `MostVisitedTilesMediator` asks for 12 tiles
  (`SuggestionsConfig.MAX_GRID_TILE_COUNT`) instead of 8 and renders 11 when
  the *Add shortcut* button is shown, so everything fits in 12 cells.
  `MostVisitedSitesBridge.setObserver()` asserted at most 8, and the CI builds
  are not official builds, so their Java assertions are on: the patch lets the
  assertion allow 12. Natively only DCHECKs look at the count, and UMA counts
  tile indexes past its limit of 10 in an overflow bucket. `MostVisitedSites`
  puts pinned shortcuts first and fills up to the count with sites from
  history (at most 10, `kTopSitesNumber`) and, while history is short,
  popular sites.
- Reordering pinned tiles by dragging works across rows: `TileMovement` keeps
  the X and Y of every slot and finds the nearest slot in two dimensions, and
  `TileDragSession` also moves the dragged tile vertically when the pinned
  tiles span rows. Sideways auto-scroll is off in the grid. In a single row
  both behave exactly as upstream.

### The address bar on the New Tab page

Upstream moves the phone toolbar to the top whenever a New Tab page shows:
`ToolbarManager` tells `ToolbarPositionController` that a New Tab page with
its fake search box is showing, the controller then puts the controls at the
top, and the page's search box stands in for the location bar until the page
scrolls it under the toolbar (`NewTabPage.isLocationBarShownInNtp()`). Patch
`0014` does this only when the address bar is set to show at the top, or its
position cannot be changed (tablets, cars), as
`ToolbarPositionController.shouldShowToolbarOnTopOnNtp()` tells:

- `ToolbarManager` reports the New Tab page with the fake search box only
  then, and `ToolbarPositionController.shouldShowToolbarOnTop(tab)`, which
  the tab switching animations use, agrees.
- `AppLaunchDrawBlocker`, which holds the first frame of a start whose first
  tab will be a New Tab page until the page exists, holds it only then too.
  Upstream holds it only in single URL bar mode, not on tablets, so that the
  toolbar does not jump to the top when the page appears; with the address
  bar at the bottom, the toolbar stays where it is. On the emulators, held
  starts took about twice as long to their first frame.
- Otherwise `NewTabPage` keeps its URL focus animations disabled
  (`NewTabPageCoordinator.setUrlFocusAnimationsDisabled()`), the state
  upstream uses while a page loads from the New Tab page: the search box does
  not merge into the toolbar, `isLocationBarShownInNtp()` is false, and the
  toolbar shows its location bar in the New Tab page's colors
  (`VisualState.NEW_TAB_SEARCH_ENGINE_NO_LOGO`). Tapping the search box
  focuses the omnibox, which moves to the top while focused, as on any page.
- When the user moves the address bar, `ToolbarPositionController` calls
  `ToolbarManager` back after it forgets the cached setting and before the
  toolbar moves, so a New Tab page that is showing switches at once.
- A New Tab page with a custom background image draws under the status bar
  (`TopInsetCoordinator`), and the toolbar at the top then takes the status
  bar's height as top padding. `ToolbarPositionController` remembers what
  `TopInsetCoordinator` asks for and applies it only while the toolbar is at
  the top, again on every move. `NewTabPage.useLightIconTint()`, which makes
  the toolbar icons white over the image, is true only while the toolbar is
  at the top, drawn over the image; moving the address bar while the page
  shows refreshes the tint through `NtpThemeStateProvider`.

## Links from other apps

When an app asks Android which apps can open a web link, Android counts an
activity whose matching intent filter takes http(s) links of every host with
the BROWSABLE category as a browser, and if a default browser is set, it
lists only that one of them. Other apps whose filters match are listed too,
except when Android opens a link itself (with `MATCH_DEFAULT_ONLY`, as
`startActivity()` does, or with the BROWSABLE and DEFAULT categories), where
they must be approved for the link's domain. The GitHub app's *Open with*
list for an Actions artifact showed Chrome, the default browser, and apps
such as VLC Mobile Remote, but not Zinc, whose web filters are all a
browser's.

Android keeps one result per activity, from the first of its filters that
matches, in the order of the manifest. Non-browser filters added to
`IntentDispatcher` after its browser filter would never be used, and put
before it, they would stop Zinc from working as the default browser. Patch
`0015` therefore adds a separate activity-alias of `ChromeLauncherActivity`,
`ZincOpenWithAlias`, with two filters for http(s) links: without a type, and
with any type, such as a download link typed `application/zip`.

- They name the host `*`, which matches every host, so Android does not
  count them as a browser's, and Zinc is listed next to the default browser.
- They leave out the DEFAULT category, so they never match when Android
  opens a link itself: links still open in the default browser, and Android
  never shows its chooser because of Zinc. An app that resolves a link
  without flags, as androidx.browser does to find the browser for Custom
  Tabs, still gets the default browser, as Android prefers a result whose
  filter has the DEFAULT category.
- When Zinc looks for apps made for a link it is about to open
  (`ExternalNavigationHandler`), it counts a `*` host as generic, like a
  browser's, and its other lookups take only DEFAULT filters.

When Zinc is the default browser, or no browser is, Android lists Zinc's
`IntentDispatcher` itself, so `ZincOpenWith` turns the alias off then, with
`PackageManager.setComponentEnabledSetting()`, rather than list Zinc twice.
Like upstream's PDF and media aliases, it checks in a deferred startup task,
in the background, and it finds the default browser the way
`DefaultBrowserInfo` does. It also checks whenever Zinc comes back to the
foreground, as the default browser can change in Android's settings
meanwhile; until it has, Zinc may be listed twice, or not at all.

`LaunchIntentDispatcher` and `IntentHandler` only look at the type of
`content:` and `file:` intents (for MHTML), so a typed link opens in a tab
like any other, and a file the server sends downloads as usual.

Settings > *Default browser*, which upstream already has, opens Android's
default apps settings, where Zinc can be chosen.

## Settings > Performance

Patch `0016` adds Settings > Performance (`ZincPerformanceSettings`, in
`chrome_java`):

| Switch | Default | What it changes |
| --- | --- | --- |
| Faster startup | on | Chromium's `AndroidStartupImprovements` feature: Find in page, reading mode and other rarely used tools are set up after the first page shows. Zinc's toolbar actions for them create them on demand. |
| Lighter tab restore | on | Chromium's `ClankStartupTabOptimizations` feature: less work for each tab restored at startup. |
| Open to a new tab | off | Patch `0018`: a start of the tabbed activity from the launcher shows a New Tab page instead of the last active tab, through the path upstream uses after hours away (`shouldShowNtpAsHomeSurfaceAtStartup`). Not on resume, after a recreate or update, in Incognito or on desktop-class devices. With the address bar at the bottom, these starts draw before the New Tab page is ready (patch `0014`, `AppLaunchDrawBlocker`). |
| Connect early | on | Chromium's `PreconnectOnTabCreation` feature: `ChromeTabCreator` asks `WarmupManager` to preconnect to a new tab's URL while the tab is created, if *Preload pages* allows it and not on low-end devices. Upstream passed `url.getScheme()`, which `WarmupManager` cannot parse as a URL, so it never preconnected; patch `0017` passes the spec. |
| Discover feed | off | The profile pref `ntp_snippets.enable` (`Pref.ENABLE_SNIPPETS`), which the New Tab page observes, so it applies at once. Patch `0019` registers it as off by default. The switch is locked when an enterprise policy sets the pref. |

The three feature switches are stored in app-level SharedPreferences
(`Chrome.Zinc.*` keys in `ChromePreferenceKeys`), not in the profile, because
they are needed before the native library loads. `ChromeApplicationImpl`
calls `ZincPerformancePrefs.applyToCommandLine()` when the browser process
starts. It adds each feature to `--enable-features` or `--disable-features`
on the Java `CommandLine` (`zinc.core.ZincFeatureSwitches`), which the native
library copies when it loads; a feature that is already in either switch, set
by hand, keeps that value. `chrome://flags` adds its own entries later, and a
feature disabled in either place stays disabled, because `FeatureList` gives
disabled features precedence.

Java code reads `AndroidStartupImprovements` and
`ClankStartupTabOptimizations` before the native library loads, through
`CachedFlag`s, whose values Chrome stores at each startup for the next one.
`ZincPerformancePrefs.setEnabled()` stores the new value there too, so that
on the next start the Java side and the native side agree.

*Restart Zinc* calls `ApplicationLifetime.terminate(/* restart= */ true)`
after a confirmation dialog.

## Google accounts

Signing in to the browser needs the Google accounts on the device, which
Chrome reads through an `AccountManagerDelegate` that only Google Chrome
provides. Chromium falls back to `NullAccountManagerDelegate`: the device
seems to have no accounts, and "Add account to device" crashed. Patch `0008`:

- makes `NullAccountManagerDelegate.createAddAccountIntent()` report that no
  intent is available instead of throwing (callers then open the system
  account settings);
- adds `AccountManagerFacadeProvider.isAccountManagementSupported()`, false
  without a real delegate, and uses it to report sign-in as unsupported. This
  hides the sign-in promos, Settings > Sign in, the first-run sign-in and the
  toolbar's sign-in button;
- turns off Mirror account consistency on Android. With Mirror, Google sites
  hand sign-in over to the browser's account UI; without it they use their
  regular web sign-in, as ChromeOS does when it has no account manager.

## Tests

- `standalone/` compiles the two `zinc.core` packages (the toolbar model and
  `ZincFeatureSwitches`) with stub annotations and runs their JUnit tests with
  Gradle, without Chromium. The toolbar model's test files are also listed in
  the toolbar's `junit` target, so they also run as part of Chromium's
  `chrome_junit_tests`.
- `ZincToolbarActionHandlerUnitTest` (Robolectric, in Chromium) checks that
  every action has a handler and is dispatched correctly.
- `DesktopSiteUtilsUnitTest` gains tests for the Web Store override.
- `scripts/verify_patches.sh` applies everything to a sparse clone of the
  pinned Chromium and runs `tools/check_zinc_tree.py`, which checks that the
  files listed in GN, the strings in `android_chrome_strings.grd` and the
  resources used by Zinc all exist, that no Zinc string is defined twice, and
  that every XML file Zinc adds or patches is well-formed, including
  `AndroidManifest.xml` as rendered from its Jinja template, with Chromium's
  own Jinja.
