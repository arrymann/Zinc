#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Smoke-tests a Zinc APK on a running emulator or device:
#
# 1. installs it, gets through the first-run screens and opens a web page;
# 2. follows a link to an extension's Chrome Web Store page, which must offer
#    "Add to Chrome" (not the mobile site's "Add to desktop"), installs the
#    extension and pins it to the toolbar;
# 3. works the extensions menu's "Pin to toolbar" row: off with the switch
#    itself and back on with the row, off and closing the menu, on again
#    with the menu opened from the app menu, and off and on in quick
#    succession, checking after each step that Zinc is still running, what
#    the switch shows, and whether the toolbar shows the puzzle button;
# 4. opens a page in a new last tab and swipes left on its address bar, which
#    must open a new tab, then right and left again, which must only switch
#    between the two tabs (answering "No thanks" first to the New Tab page's
#    sheet about customizing it, whose scrim takes the swipes);
# 5. checks that the New Tab page keeps the address bar at the bottom, along
#    with the page's own search box;
# 6. checks that the New Tab page's shortcuts form rows of 4, at most 3;
# 7. checks that Android lists Zinc once, through its Open with entry, among
#    the apps that can open a web link, also a download link typed
#    application/zip, when an app asks the way the GitHub app does for an
#    Actions artifact while another browser is the default, and that a link
#    still opens in that browser (checked right after installing);
# 8. starts Zinc from the launcher 5 times after stopping it, logs how long
#    each start took ("TotalTime" of "am start -W") and checks that Zinc
#    shows the last page again;
# 9. opens Settings > Performance, checks what its switches show at first,
#    turns "Open to a new tab" on and restarts Zinc with "Restart Zinc";
# 10. starts Zinc from the launcher again, which must now show a New Tab
#    page, 5 times, and logs the times. These starts restore the New Tab page
#    of the start before, and their median must be at most 1.5 times that of
#    the starts in step 8: with the address bar at the bottom, Zinc must not
#    hold its first frame until the New Tab page is ready. The times are also
#    saved to startup-times.txt;
# 11. checks that Zinc still has its Open with entry, and that picking the
#    entry, as from the GitHub app's list, opens the link in Zinc, also a
#    link typed application/zip. Then makes Zinc the default browser: a link
#    must open in Zinc, also before Zinc starts again, and once Zinc has
#    started, Android must list Zinc once, as the browser. Then makes the
#    previous default browser the default again and brings Zinc back to the
#    foreground, which must bring the entry back.
#
# The extensions menu is opened with the puzzle button when the toolbar has
# room for it, and from the app menu otherwise. Saves a screenshot and a UI
# dump of every step, plus logcat, to OUT_DIR, and fails if Zinc crashed or a
# step did not do what it should. Needs internet access.
#
# Usage: scripts/ci/device_smoke_test.sh APK_DIR OUT_DIR

set -uo pipefail

apk_dir="${1:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
out="${2:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
pkg="app.zinc.browser"
test_url="https://example.com/"
# The extension to install: Dark Reader.
store_id="eimadpbcbfnmbkopoojfekhnkhdbieeh"
store_name="Dark Reader"
link_port=8765
ui_tool="$(cd "$(dirname "$0")/../../tools" && pwd)/device_ui.py"
mkdir -p "${out}"

puzzle="id:extensions_menu_button"
app_menu="id:menu_button"
pin_row="id:extensions_menu_pin_menu_icon_button"
pin_switch="id:extensions_menu_button_pinning_toggle"
menu_close="id:extensions_menu_close_button"
# The start of the tip Zinc shows after the first unpin.
tip_text="Manage your extensions in"

step=0
last_dump=""
last_summary=""
failures=0
server_pid=""
cold_start_median=""

log() { echo "[smoke] $*"; }

fail() {
  log "FAIL: $*"
  failures=$((failures + 1))
}

# dump_ui FILE: saves a UI dump of all windows to FILE, so that popups such as
# the extensions menu are in it together with the toolbar. Falls back to the
# focused window if that does not work.
dump_ui() {
  local args
  for args in "--windows" ""; do
    adb shell rm -f /sdcard/zinc_ui.xml > /dev/null 2>&1
    # shellcheck disable=SC2086
    adb shell uiautomator dump ${args} /sdcard/zinc_ui.xml > /dev/null 2>&1
    adb exec-out cat /sdcard/zinc_ui.xml > "$1" 2> /dev/null
    if grep -q "<node" "$1" 2> /dev/null; then
      return 0
    fi
  done
  return 1
}

# snap NAME: saves a screenshot and a UI dump as NN-NAME.png/.xml and logs
# what is on the screen. Answers "<app> isn't responding" dialogs first: a
# slow emulator shows them for its own launcher, which is closed; for Zinc
# the test records a failure and waits.
snap() {
  step=$((step + 1))
  local base summary attempt
  base="$(printf '%02d' "${step}")-$1"
  last_dump="${out}/${base}.xml"
  for attempt in 1 2 3 4 5; do
    dump_ui "${last_dump}"
    summary="$(python3 -I "${ui_tool}" --summary "${last_dump}")"
    [[ "${summary}" == *"isn't responding"* ]] || break
    log "Screen ${base}: ${summary}"
    if [[ "${summary}" == *"Zinc isn't responding"* ]]; then
      fail "Zinc stopped responding (ANR) at ${base}"
      tap "id:aerr_wait" "text:Wait" || break
    else
      tap "id:aerr_close" "text:Close app" "id:aerr_wait" "text:Wait" || break
    fi
    sleep 5
  done
  adb exec-out screencap -p > "${out}/${base}.png" 2> /dev/null
  if [[ "${summary}" == "${last_summary}" ]]; then
    log "Screen ${base}: unchanged"
  else
    log "Screen ${base}: ${summary}"
    last_summary="${summary}"
  fi
}

# has SELECTOR...: whether the last UI dump has a matching view.
has() {
  python3 -I "${ui_tool}" "${last_dump}" "$@" > /dev/null
}

# tap SELECTOR...: taps the first view of the last UI dump that matches.
tap() {
  local found x y matched
  found="$(python3 -I "${ui_tool}" "${last_dump}" "$@")" || return 1
  read -r x y matched <<< "${found}"
  log "Tapping ${matched} at ${x} ${y}"
  adb shell input tap "${x}" "${y}"
}

# crashed: whether Zinc crashed since logcat was cleared.
crashed() {
  adb logcat -d -b crash > "${out}/crash.txt" 2> /dev/null
  grep -q "${pkg}" "${out}/crash.txt"
}

# check NAME: records a failure if Zinc crashed or is no longer running.
check() {
  if crashed; then
    fail "Zinc crashed during: $1"
    return 1
  fi
  if ! adb shell pidof "${pkg}" > /dev/null; then
    fail "Zinc is not running after: $1"
    return 1
  fi
  log "OK: $1"
}

finish() {
  [[ -n "${server_pid}" ]] && kill "${server_pid}" 2> /dev/null
  adb logcat -d -v threadtime > "${out}/logcat.txt" 2> /dev/null
  adb logcat -d -b crash > "${out}/crash.txt" 2> /dev/null
  if [[ -s "${out}/crash.txt" ]]; then
    log "Crash buffer:"
    cat "${out}/crash.txt"
  fi
  # Zinc's processes, from ActivityManager's "Start proc PID:app.zinc.browser"
  # lines.
  local pids
  pids="$(grep -oE "Start proc [0-9]+:${pkg//./\\.}[:/]" "${out}/logcat.txt" |
    grep -oE '[0-9]+' | sort -u | paste -sd '|' -)"
  log "Errors logged by Zinc's processes (${pids:-none found}; last 80):"
  if [[ -n "${pids}" ]]; then
    awk -v pids="^(${pids})$" '$3 ~ pids && ($5 == "E" || $5 == "F")' \
      "${out}/logcat.txt" | tail -n 80
  fi
  log "${failures} failure(s)"
  [[ "${failures}" == 0 ]]
  exit
}

# wait_for SECONDS NAME SELECTOR...: takes a snapshot every 5 seconds until
# one has a matching view. Fails after SECONDS or if Zinc crashed.
wait_for() {
  local seconds="$1" name="$2" i
  shift 2
  for ((i = 1; i * 5 <= seconds; i++)); do
    sleep 5
    snap "${name}-${i}"
    has "$@" && return 0
    crashed && return 1
  done
  return 1
}

# scroll_up SELECTOR: swipes the content of the matching view up.
scroll_up() {
  local found x y
  found="$(python3 -I "${ui_tool}" "${last_dump}" "$1")" || return 1
  read -r x y _ <<< "${found}"
  adb shell input swipe "${x}" "$((y + 100))" "${x}" "$((y - 100))" 300
  sleep 2
}

# open_menu NAME: opens the extensions menu, with the puzzle button when the
# toolbar shows it and from the app menu otherwise. Succeeds if the menu
# shows the "Pin to toolbar" row.
open_menu() {
  if has "${menu_close}" && has "${pin_row}"; then
    log "The extensions menu is already open"
    return 0
  fi
  if has "${puzzle}"; then
    log "Opening the extensions menu with the puzzle button"
    tap "${puzzle}" || return 1
  else
    log "Opening the extensions menu from the app menu"
    tap "${app_menu}" || return 1
    sleep 3
    snap "$1-app-menu"
    # The app menu has "Open extensions menu" either as an item or in its
    # "Extensions" submenu, possibly below the fold.
    local attempt
    for attempt in 1 2 3; do
      if tap "text:Open extensions menu"; then
        break
      elif tap "text:Extensions"; then
        sleep 3
        snap "$1-submenu"
      else
        scroll_up "id:app_menu_list"
        snap "$1-app-menu-scrolled"
      fi
      [[ "${attempt}" == 3 ]] && return 1
    done
  fi
  sleep 4
  snap "$1"
  has "${pin_row}"
}

# close_menu NAME: closes the extensions menu with its close button, after
# closing a context menu that is open on top of it.
close_menu() {
  local attempt
  for attempt in 1 2 3; do
    if has "id:menu_list"; then
      log "Closing the context menu with Back"
      adb shell input keyevent KEYCODE_BACK
    elif has "${menu_close}"; then
      tap "${menu_close}"
    else
      return 0
    fi
    sleep 4
    snap "$1"
  done
  has "${menu_close}" && fail "the extensions menu did not close"
}

# switch_state: what the menu's "Pin to toolbar" switch shows in the last
# snapshot: on, off or unknown.
switch_state() {
  case "${last_summary}" in
    *"#${pin_switch#id:}[on]"*) echo on ;;
    *"#${pin_switch#id:}[off]"*) echo off ;;
    *) echo unknown ;;
  esac
}

# toggle_pin NAME SELECTOR...: taps the first matching part of the "Pin to
# toolbar" row and checks that the switch flipped. After the first unpin
# Zinc shows a tip about the app menu; on small screens it covers the row and
# the next tap only closes it, so such a tap is repeated. Returns 1 if Zinc
# crashed (left to the caller's check) or the switch did not flip.
toggle_pin() {
  local name="$1" before after had_tip attempt
  shift
  before="$(switch_state)"
  for attempt in 1 2; do
    had_tip=no
    [[ "${last_summary}" == *"${tip_text}"* ]] && had_tip=yes
    tap "$@" || { fail "no Pin to toolbar row at ${name}"; return 1; }
    sleep 5
    snap "${name}"
    crashed && return 1
    after="$(switch_state)"
    if [[ "${after}" != "${before}" ]]; then
      log "OK: the switch went from ${before} to ${after}"
      return 0
    fi
    if [[ "${had_tip}" == yes && "${attempt}" == 1 ]]; then
      log "The tap only closed the tip that covered the row; tapping again"
    else
      break
    fi
  done
  fail "the switch stayed ${before} at ${name}"
  return 1
}

# expect_puzzle WHEN: checks that the toolbar shows the puzzle button when
# "Pin to toolbar" is on and there is room, and hides it otherwise. Uses the
# switch state of the last snapshot with the menu open, ${pinned}.
expect_puzzle() {
  local want=no shown=no
  [[ "${pinned}" == on ]] && want="${room}"
  has "${puzzle}" && shown=yes
  if [[ "${shown}" == "${want}" ]]; then
    log "OK: puzzle button shown: ${shown} ${1}"
  else
    fail "puzzle button shown: ${shown}, expected ${want} ${1}"
  fi
}

# serve_link_page: serves a page with a link to the extension's Web Store
# page to the device, at http://localhost:${link_port}/store-link.html.
serve_link_page() {
  local dir="${out}/www"
  mkdir -p "${dir}"
  {
    echo '<!doctype html>'
    echo '<meta name="viewport" content="width=device-width, initial-scale=1">'
    echo '<title>Zinc device test</title>'
    echo "<a href=\"https://chromewebstore.google.com/detail/${store_id}\""
    echo '   style="display: block; padding: 48px 16px; font-size: 28px"'
    echo '   >Open the Web Store</a>'
  } > "${dir}/store-link.html"
  python3 -m http.server "${link_port}" --bind 127.0.0.1 --directory "${dir}" \
    > "${out}/http-server.txt" 2>&1 &
  server_pid=$!
  adb reverse "tcp:${link_port}" "tcp:${link_port}" > /dev/null
}

# install_extension: installs the extension from the Web Store, reached
# through a link the way people get there from search results. Succeeds when
# the extensions menu lists the extension (the store page then offers
# "Remove from Chrome", but the extension may open its own page on top).
install_extension() {
  serve_link_page
  adb shell am start -a android.intent.action.VIEW \
    -d "http://localhost:${link_port}/store-link.html" -p "${pkg}" > /dev/null
  if ! wait_for 40 "link-page" "text:Open the Web Store" \
      "desc:Open the Web Store"; then
    fail "the page with the Web Store link did not load"
    return 1
  fi
  tap "text:Open the Web Store" "desc:Open the Web Store"
  if ! wait_for 120 "store" "text:Add to Chrome" "desc:Add to Chrome" \
      "text:Add to desktop" "desc:Add to desktop"; then
    fail "the Web Store page did not offer Add to Chrome"
    return 1
  fi
  if has "text:Add to desktop" "desc:Add to desktop"; then
    fail "the Web Store offered Add to desktop after a link"
    return 1
  fi
  log "OK: the Web Store offers Add to Chrome after a link"
  # Tap Add to Chrome where a fresh snapshot shows it, and again if the
  # install dialog does not come: a page that is still loading can move the
  # button between the snapshot and the tap.
  local tries taps=0
  for tries in 1 2 3; do
    sleep 3
    snap "store-ready-${tries}"
    has "text:Add extension" && break
    # The store shows browsers it does not take for Chrome a promo ("Switch
    # to Chrome?", or one about Gemini in Chrome) that can cover Add to
    # Chrome on a narrow screen. Close it.
    if tap "desc:Don't use Chrome" "text:Don't use Chrome"; then
      sleep 3
      snap "store-promo-closed-${tries}"
    fi
    tap "text:Add to Chrome" "desc:Add to Chrome" || break
    taps=$((taps + 1))
    wait_for 15 "install-dialog-${tries}" "text:Add extension" && break
    crashed && break
    log "No install dialog yet after tapping Add to Chrome (try ${tries} of 3)"
  done
  if ! has "text:Add extension"; then
    fail "Add to Chrome did not show the install dialog"
    return 1
  fi
  if ((taps > 1)); then
    log "Note: the install dialog came after ${taps} taps on Add to Chrome"
  fi
  tap "text:Add extension"
  local i
  for i in 1 2 3 4; do
    sleep 15
    snap "installing-${i}"
    crashed && return 1
    if open_menu "installed-menu-${i}" && has "text:${store_name}"; then
      log "OK: ${store_name} is installed"
      close_menu "installed-menu-closed"
      return 0
    fi
    close_menu "installed-menu-${i}-closed"
  done
  fail "${store_name} did not install"
  return 1
}

# pin_extension: pins the extension with its menu in the extensions menu,
# unless Chromium already pinned it when it was installed.
pin_extension() {
  open_menu "menu-pin" || { fail "the extensions menu did not open"; return 1; }
  if ! has "text:${store_name}"; then
    fail "the extensions menu does not list ${store_name}"
    close_menu "menu-pin-closed"
    return 1
  fi
  tap "id:extensions_menu_item_context_menu"
  sleep 3
  snap "extension-context-menu"
  # The context menu lists "Pin to toolbar" or "Unpin from toolbar"; it is
  # the topmost window, so it comes before the extensions menu's own
  # "Pin to toolbar" row in the dump.
  if has "text:Unpin from toolbar"; then
    log "${store_name} is already pinned"
  elif has "id:menu_list" && tap "text:Pin to toolbar"; then
    sleep 4
    snap "extension-pinned"
    [[ "${last_summary}" == *"${store_name} is pinned"* ]] ||
      fail "${store_name} did not get pinned"
  else
    fail "the menu of ${store_name} has no Pin to toolbar item"
  fi
  close_menu "menu-pin-closed"
  if has "desc:${store_name}"; then
    log "The toolbar shows ${store_name}"
  else
    log "The toolbar has no room for ${store_name}"
  fi
}

# tab_count: prints the number of tabs, from the description of the tab
# switcher button ("See 3 tabs").
tab_count() {
  python3 -I "${ui_tool}" --attr content-desc "${last_dump}" \
    "id:zinc_button_tab_switcher" "id:tab_switcher_button" |
    grep -oE '[0-9]+' | head -n 1
}

# wait_for_tabs COUNT NAME: takes a snapshot every 5 seconds until there are
# COUNT tabs, for up to 30 seconds.
wait_for_tabs() {
  local i
  for i in 1 2 3 4 5 6; do
    sleep 5
    snap "$2-${i}"
    [[ "$(tab_count)" == "$1" ]] && return 0
    crashed && return 1
  done
  return 1
}

# url_text: prints the address bar's text.
url_text() {
  python3 -I "${ui_tool}" --attr text "${last_dump}" "id:url_bar"
}

# dismiss_ntp_tip NAME: answers "No thanks" to the "Now you can customize your
# homepage" sheet that Chromium shows on a later New Tab page, whose scrim
# takes the touches meant for the toolbar, and takes a snapshot.
dismiss_ntp_tip() {
  has "id:theme_tip_title" || return 0
  tap "id:cancel_button" "text:No thanks" || return 0
  sleep 3
  snap "$1"
}

# diagnose_swipe: logs, once, what decides whether a toolbar swipe reaches
# Zinc and starts a swipe: the navigation mode (with gesture navigation, the
# launcher takes sideways swipes along the bottom of the screen), the
# keyboard, the toolbar's views and the launcher's last input consumers.
diagnosed=no
diagnose_swipe() {
  [[ "${diagnosed}" == no ]] || return 0
  diagnosed=yes
  log "Diagnostics for the toolbar swipe:"
  log "Navigation mode: $(adb shell settings get secure navigation_mode | tr -d '\r')"
  adb shell dumpsys input_method | grep -E "mInputShown|mImeWindowVis" | head -n 3
  adb shell dumpsys activity top |
    grep -E "app:id/(control_container|toolbar_container|toolbar|location_bar|url_bar|toolbar_buttons)([} ]|$)" |
    sed -E 's/^ +//' | cut -c1-180 | head -n 12
  local tis
  tis="$(adb shell dumpsys activity services |
    grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.]*TouchInteractionService' | head -n 1)"
  if [[ -n "${tis}" ]]; then
    log "The launcher's input consumers (${tis}):"
    adb shell dumpsys activity service "${tis}" |
      grep -iE "consumer|pilfer|quick ?switch" | cut -c1-180 | tail -n 15
  fi
}

# swipe_toolbar left|right NAME: swipes sideways on the toolbar and takes a
# snapshot. The swipe starts on the address bar, or in the middle of the
# toolbar if it shows no address bar (as on the New Tab page with the address
# bar at the top, where the page's search box stands in for it), and ends
# near the far edge of the toolbar.
#
# Zinc switches tabs only if the swipe goes on for 90dp after Zinc first sees
# it move, and a busy Zinc first sees the move late, all at once: a short,
# quick swipe then bounces back. So the swipe is long and slow, and starts
# once Zinc has had time for the work that the last UI dump gave it.
swipe_toolbar() {
  local bounds x1 y1 x2 y2 y from to
  dismiss_ntp_tip "$2-tip-dismissed"
  if ! bounds="$(python3 -I "${ui_tool}" --bounds "${last_dump}" "id:toolbar")"; then
    fail "no toolbar to swipe on"
    return 1
  fi
  read -r x1 y1 x2 y2 <<< "${bounds}"
  if [[ "$1" == left ]]; then
    to=$((x1 + (x2 - x1) * 5 / 100))
  else
    to=$((x1 + (x2 - x1) * 95 / 100))
  fi
  if bounds="$(python3 -I "${ui_tool}" --bounds "${last_dump}" "id:location_bar")"; then
    read -r x1 y1 x2 y2 <<< "${bounds}"
    if [[ "$1" == left ]]; then
      from=$((x1 + (x2 - x1) * 9 / 10))
    else
      from=$((x1 + (x2 - x1) / 10))
    fi
  elif [[ "$1" == left ]]; then
    from=$((x1 + (x2 - x1) * 55 / 100))
  else
    from=$((x1 + (x2 - x1) * 45 / 100))
  fi
  y=$(((y1 + y2) / 2))
  log "Swiping $1 on the toolbar from ${from} to ${to} at ${y}"
  sleep 2
  adb shell input swipe "${from}" "${y}" "${to}" "${y}" 600
  sleep 4
  snap "$2"
}

# check_ntp_address_bar NAME: checks that the New Tab page of the last
# snapshot shows the address bar at the bottom of the screen, as on any other
# page, rather than at the top, and still shows the page's own search box.
# Answers the New Tab page's sheet about customizing it first, which then
# takes the snapshot NAME.
check_ntp_address_bar() {
  local bounds x1 y1 x2 y2
  dismiss_ntp_tip "$1"
  if ! bounds="$(python3 -I "${ui_tool}" --bounds "${last_dump}" \
      "id:location_bar")" || ! has "id:url_bar"; then
    fail "the New Tab page should show the address bar at the bottom," \
      "but shows none"
    return 1
  fi
  read -r x1 y1 x2 y2 <<< "${bounds}"
  if ((y1 < screen_height / 2)); then
    fail "the New Tab page should show the address bar at the bottom of the" \
      "${screen_height}-pixel screen, not at ${y1}-${y2}"
    return 1
  fi
  if ! has "id:search_box"; then
    fail "the New Tab page should still show its search box"
    return 1
  fi
  log "OK: the New Tab page shows the address bar at the bottom, at" \
    "${y1}-${y2} of ${screen_height}, and its search box"
}

# show_tiles NAME: scrolls the New Tab page so that its shortcuts are in view,
# and takes a snapshot.
show_tiles() {
  local bounds x1 y1 x2 y2 x target
  if bounds="$(python3 -I "${ui_tool}" --bounds "${last_dump}" \
      "id:mv_tiles_container" "id:mv_tiles_layout")"; then
    read -r x1 y1 x2 y2 <<< "${bounds}"
    target=$((screen_height / 6))
    if ((y1 > target + 40)); then
      x=$(((x1 + x2) / 2))
      log "Scrolling the shortcuts up from ${y1} to ${target}"
      adb shell input swipe "${x}" "$((y1 - 10))" "${x}" "${target}" 800
      sleep 2
    fi
  fi
  snap "$1"
}

# check_tile_grid: checks that the New Tab page's shortcuts form rows of 4,
# at most 3, as many as they need, and do not scroll sideways (Chromium's
# single row does: its scroll view is then "scrollable" for accessibility).
check_tile_grid() {
  local result cells rows per_row widest needed scrollable
  result="$(python3 -I "${ui_tool}" --grid "${last_dump}" "id:tile_view_title")"
  scrollable="$(python3 -I "${ui_tool}" --attr scrollable "${last_dump}" \
    "id:mv_tiles_container")"
  log "Shortcuts: ${result} (scrollable: ${scrollable:-?})"
  if [[ "${scrollable}" == true ]]; then
    fail "the shortcuts scroll sideways instead of forming a grid"
  fi
  cells="$(sed -E 's/.*cells=([0-9]+).*/\1/' <<< "${result}")"
  rows="$(sed -E 's/.*rows=([0-9]+).*/\1/' <<< "${result}")"
  per_row="$(sed -E 's/.*per_row=([0-9,]+).*/\1/' <<< "${result}")"
  widest="$(tr ',' '\n' <<< "${per_row}" | sort -n | tail -n 1)"
  needed=$(((cells + 3) / 4))
  if ((cells == 0)); then
    fail "the New Tab page shows no shortcuts"
  elif ((widest > 4 || rows > 3 || rows != needed)); then
    fail "the shortcuts should form rows of 4, at most 3, not ${per_row}"
  else
    log "OK: ${cells} shortcuts in ${rows} row(s): ${per_row}"
  fi
}

# zinc_entries INTENT_ARGS...: prints Zinc's activities, one per line, among
# those that Android lists for a VIEW intent with the given data and type
# options (as for "am start") and no category, when an app asks without
# flags. That is how an app such as GitHub's builds its "Open with" list:
# Android then lists the default browser, but no other browser, and the
# apps whose web filters do not make them a browser, such as Zinc's Open
# with entry.
zinc_entries() {
  adb shell cmd package query-activities --brief \
    -a android.intent.action.VIEW "$@" | tr -d '\r' |
    grep -E "^ *${pkg//./\\.}/" | sed -E 's/^ +//'
}

# offers_zinc NAME WANT INTENT_ARGS...: checks that Android lists Zinc once,
# as the activity WANT, for such an intent.
offers_zinc() {
  local name="$1" want="$2" entries
  shift 2
  entries="$(zinc_entries "$@")"
  if [[ "${entries}" == "${want}" ]]; then
    log "OK: Android lists Zinc once for ${name} (${entries})"
  elif [[ -z "${entries}" ]]; then
    fail "Android does not list Zinc for ${name}"
  else
    fail "Android should list Zinc once for ${name}, as ${want}, not as" \
      "$(paste -sd ' ' - <<< "${entries}")"
  fi
}

# wait_offers_zinc SECONDS NAME WANT INTENT_ARGS...: waits up to SECONDS
# until Android lists Zinc once, as WANT, for such an intent, as Zinc
# updates its Open with entry in the background, then checks it.
wait_offers_zinc() {
  local seconds="$1" name="$2" want="$3" i
  shift 3
  for ((i = 0; i < seconds; i += 3)); do
    [[ "$(zinc_entries "$@")" == "${want}" ]] && break
    sleep 3
  done
  offers_zinc "${name}" "${want}" "$@"
}

# opens_in NAME WANT INTENT_ARGS...: checks that Android resolves an intent
# with the given options (as for "am start", plus --query-flags) to WANT: an
# activity (PACKAGE/CLASS), or any activity of a package.
opens_in() {
  local name="$1" want="$2" found
  shift 2
  found="$(adb shell cmd package resolve-activity --brief "$@" |
    tr -d '\r' | tail -n 1 | sed -E 's/^ +//')"
  if [[ "${found}" == "${want}" || "${found%%/*}" == "${want}" ]]; then
    log "OK: ${name} opens in ${found}"
  else
    fail "${name} should open in ${want}, not in ${found:-nothing}"
    log "Activities that match it:" "$(adb shell cmd package \
      query-activities --brief "$@" | tr -d '\r' | paste -sd ' ' -)"
  fi
}

# picks_zinc NAME MARK INTENT_ARGS...: starts Zinc's Open with entry for
# ${test_url}?MARK, with the given type options, the way an app such as
# GitHub's does when Zinc is picked from its Open with list: an intent for
# the entry itself, without a category, which Android delivers only if it
# matches one of the entry's filters. Checks that Zinc then shows the page.
picks_zinc() {
  local name="$1" mark="$2" result i
  shift 2
  result="$(timeout 90 adb shell am start -W -n "${alias_entry}" \
    -a android.intent.action.VIEW -d "${test_url}?${mark}" "$@" 2>&1 |
    tr -d '\r')"
  if grep -qE '^Error|Exception' <<< "${result}"; then
    fail "Android did not start Zinc's Open with entry for ${name}:" \
      "$(paste -sd ' ' - <<< "${result}")"
    return 1
  fi
  for i in 1 2 3 4 5 6; do
    sleep 5
    snap "${mark}-${i}"
    dismiss_promo "${mark}-${i}-promo"
    [[ "$(url_text)" == *"${mark}"* ]] && break
    crashed && break
  done
  check "picking Zinc for ${name}" || return 1
  if [[ "$(url_text)" == *"${mark}"* ]]; then
    log "OK: picking Zinc for ${name} opened it in Zinc"
  else
    fail "picking Zinc for ${name} should open ${test_url}?${mark} in Zinc," \
      "not '$(url_text)'"
  fi
}

# role_holder: prints the package of the default browser, if any.
role_holder() {
  adb shell cmd role get-role-holders "${browser_role}" | tr -d '\r'
}

# scroll_list SELECTOR up|down: drags the content of the matching view (or
# of the middle of the screen, if none matches) by a third of its height,
# slowly so that it barely flings, to show what is below (up) or above
# (down), and waits for it to settle.
scroll_list() {
  local bounds x1 y1 x2 y2 x from to
  if ! bounds="$(python3 -I "${ui_tool}" --bounds "${last_dump}" "$1")"; then
    bounds="0 $((screen_height / 4)) ${screen_width} $((screen_height * 3 / 4))"
  fi
  read -r x1 y1 x2 y2 <<< "${bounds}"
  x=$(((x1 + x2) / 2))
  from=$((y1 + (y2 - y1) * 2 / 3))
  to=$((y1 + (y2 - y1) / 3))
  if [[ "$2" == down ]]; then
    local swap="${from}"
    from="${to}"
    to="${swap}"
  fi
  adb shell input swipe "${x}" "${from}" "${x}" "${to}" 1500
  sleep 2
}

# open_performance NAME: opens Settings from the app menu, then Performance,
# scrolling down to the items when needed. Succeeds when the page shows its
# first switch.
open_performance() {
  local i
  tap "${app_menu}" || return 1
  sleep 3
  snap "$1-app-menu"
  for i in 1 2 3 4 5 6; do
    tap "text:Settings" && break
    [[ "${i}" == 6 ]] && return 1
    scroll_list "id:app_menu_list" up
    snap "$1-app-menu-${i}"
  done
  sleep 4
  snap "$1-settings"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    tap "text:Performance" && break
    [[ "${i}" == 10 ]] && return 1
    scroll_list "id:recycler_view" up
    snap "$1-settings-${i}"
  done
  sleep 4
  snap "$1"
  has "text:Faster startup"
}

# show_row NAME up|down TITLE [switch]: scrolls the Settings page in the
# given direction until it shows the row titled TITLE, with its switch if
# "switch" is given, for at most 6 drags.
show_row() {
  local i
  for i in 0 1 2 3 4 5 6; do
    if has "text:$3"; then
      [[ "${4:-}" != switch ]] && return 0
      python3 -I "${ui_tool}" --switch "${last_dump}" "text:$3" > /dev/null &&
        return 0
    fi
    [[ "${i}" == 6 ]] && return 1
    scroll_list "id:recycler_view" "$2"
    snap "$1-${i}"
  done
}

# collect_switches NAME TITLE...: scrolls Settings > Performance down from
# where it is to its last row, "Restart Zinc", and records in "switches"
# what the switch of each row titled TITLE shows when it is first seen.
declare -A switches
collect_switches() {
  local name="$1" i title state
  shift
  switches=()
  for i in 1 2 3 4 5 6 7; do
    for title in "$@"; do
      if [[ -z "${switches[${title}]:-}" ]] && state="$(python3 -I \
          "${ui_tool}" --switch "${last_dump}" "text:${title}")"; then
        switches["${title}"]="${state}"
      fi
    done
    has "text:Restart Zinc" && return 0
    scroll_list "id:recycler_view" up
    snap "${name}-${i}"
  done
}

# dismiss_promo NAME: answers Cancel to Android's "Set Zinc as your default
# browser app?" dialog, which Chromium asks Android to show at its third
# start or later when another browser than Chrome, or none, is the default,
# and takes the snapshot NAME.
dismiss_promo() {
  has "text:Set as default" || return 0
  log "Declining Android's dialog about the default browser"
  tap "text:Cancel" "text:CANCEL" "id:button2" ||
    adb shell input keyevent KEYCODE_BACK
  sleep 3
  snap "$1"
}

# cold_starts NAME COUNT: starts Zinc from the launcher COUNT times, each
# time after stopping it ("am start -S -W"), and logs how long each start
# took until Zinc showed its first frame and the median, also in
# startup-times.txt, and leaves the median in cold_start_median. Waits 10
# seconds after each start, so that the page loads and Zinc settles, then
# takes a snapshot. Leaves Zinc running.
cold_starts() {
  local name="$1" count="$2" i result total activity times=() median
  for ((i = 1; i <= count; i++)); do
    result="$(timeout 90 adb shell am start -S -W \
      -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
      -n "${launcher}" | tr -d '\r')"
    total="$(grep -oE '^TotalTime: [0-9]+' <<< "${result}" | grep -oE '[0-9]+')"
    activity="$(grep -E '^Activity: ' <<< "${result}" | cut -d ' ' -f 2)"
    log "Start ${i} of ${count}: ${total:-?} ms to the first frame of" \
      "${activity:-no activity}"
    [[ -n "${total}" ]] && times+=("${total}")
    sleep 10
    snap "${name}-${i}"
    dismiss_promo "${name}-${i}-promo"
    crashed && break
  done
  median="$(printf '%s\n' "${times[@]}" | sort -n |
    awk '{v[NR] = $1} END {if (NR) print v[int((NR + 1) / 2)]}')"
  log "${name}: ${times[*]:-no times} ms; median ${median:-?} ms"
  echo "${name}: ${times[*]:-no times} ms; median ${median:-?} ms" \
    >> "${out}/startup-times.txt"
  cold_start_median="${median}"
}

adb wait-for-device
log "Device ABIs: $(adb shell getprop ro.product.cpu.abilist)"
log "Display: $(adb shell wm size | tr -d '\r' | tail -n 1)," \
  "$(adb shell wm density | tr -d '\r' | tail -n 1)"
screen_height="$(adb shell wm size | tr -d '\r' | tail -n 1 |
  grep -oE '[0-9]+x[0-9]+' | cut -d x -f 2)"
screen_height="${screen_height:-1920}"
screen_width="$(adb shell wm size | tr -d '\r' | tail -n 1 |
  grep -oE '[0-9]+x[0-9]+' | cut -d x -f 1)"
screen_width="${screen_width:-1080}"

# With gesture navigation, the launcher takes swipes that start in a strip
# along the bottom of the screen, such as sideways ones to switch apps, and
# the navigation bar keeps apps' controls out of that strip. The emulator's
# default screen has hardware keys instead of a navigation bar, which puts
# Zinc's toolbar in the strip, so use 3-button navigation there, like phones
# with hardware keys.
nav_bar=no
windows="$(adb shell dumpsys window windows)"
if grep -qE "Window\{[0-9a-f]+ u0 NavigationBar" <<< "${windows}"; then
  nav_bar=yes
fi
nav_mode="$(adb shell settings get secure navigation_mode | tr -d '\r')"
log "Navigation bar: ${nav_bar}; navigation mode: ${nav_mode}" \
  "(0: 3-button, 2: gestures)"
if [[ "${nav_bar}" == no && "${nav_mode}" != 0 ]]; then
  log "Switching to 3-button navigation"
  adb shell cmd overlay enable-exclusive --category \
    com.android.internal.systemui.navbar.threebutton
  sleep 5
  log "Navigation mode: $(adb shell settings get secure navigation_mode | tr -d '\r')"
fi

apk="$(ls "${apk_dir}"/*.apk | head -n 1)"
log "Installing ${apk}"
adb install -r -g "${apk}" 2>&1 | tee "${out}/install.txt"
if ! adb shell pm path "${pkg}" > /dev/null; then
  fail "the APK did not install"
  finish
fi

log "== Links from other apps"
browser_role="android.app.role.BROWSER"
# Zinc's activities for web links: the browser's, and the Open with entry,
# which Zinc keeps on while another browser is the default.
browser_entry="${pkg}/com.google.android.apps.chrome.IntentDispatcher"
alias_entry="${pkg}/org.chromium.chrome.browser.zinc.ZincOpenWithAlias"
# A link as Android resolves it for startActivity(), with MATCH_DEFAULT_ONLY.
open_link=(--query-flags 0x10000 -a android.intent.action.VIEW
  -d "https://example.com/")
default_browser="$(role_holder)"
log "Default browser: ${default_browser:-none}"
if [[ -n "${default_browser}" && "${default_browser}" != "${pkg}" ]]; then
  offers_zinc "a web link" "${alias_entry}" -d "https://example.com/"
  offers_zinc "a download link typed application/zip" "${alias_entry}" \
    -d "https://example.com/artifact.zip" -t application/zip
  opens_in "a link" "${default_browser}" "${open_link[@]}"
else
  log "No other browser is the default: skipping the Open with checks"
fi
launcher="$(adb shell cmd package resolve-activity --brief "${pkg}" |
  tr -d '\r' | grep -E "^ *${pkg//./\\.}/" | tail -n 1 | sed -E 's/^ +//')"
log "Launcher activity: ${launcher:-not found}"

adb logcat -c
adb logcat -b crash -c
log "Starting Zinc"
adb shell monkey -p "${pkg}" -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1

# Get through the first-run screens, then open a web page so that the toolbar
# is in its usual state.
opened_page=0
reached=0
for i in $(seq 1 36); do
  sleep 5
  snap "start-${i}"
  crashed && break
  if has "${app_menu}" "id:ntp_content" "id:url_bar"; then
    if [[ "${opened_page}" == 1 ]] && has "${app_menu}"; then
      reached=1
      break
    fi
    if [[ "${opened_page}" == 0 ]]; then
      log "Opening ${test_url}"
      adb shell am start -a android.intent.action.VIEW -d "${test_url}" \
        -p "${pkg}" > /dev/null
      opened_page=1
    fi
    continue
  fi
  tap "id:signin_fre_continue_button" "id:signin_fre_dismiss_button" \
    "text:Accept & continue" "text:Continue" "text:Use without an account" \
    "text:No thanks" "text:No, thanks" "text:Not now" "text:Got it" \
    "text:Skip" "text:Done" || true
done
if [[ "${reached}" != 1 ]]; then
  check "start-up"
  fail "never reached the browser toolbar"
  finish
fi
check "start-up" || finish

log "== Installing ${store_name} from the Chrome Web Store through a link"
if install_extension; then
  check "installing ${store_name}" || finish
  log "== Pinning ${store_name}"
  pin_extension
  check "pinning ${store_name}" || finish
else
  check "trying to install ${store_name}" || finish
fi

room=no
if has "${puzzle}"; then
  room=yes
  log "The toolbar shows the puzzle button"
else
  log "The toolbar has no room for the puzzle button"
fi

log "== Pin to toolbar: off with the switch itself, on with the row"
open_menu "menu" || { fail "the extensions menu did not open"; finish; }
check "opening the extensions menu" || finish
pinned="$(switch_state)"
[[ "${pinned}" == on ]] || fail "Pin to toolbar should be on at first, not ${pinned}"
toggle_pin "switch-off" "${pin_switch}" "${pin_row}"
check "switching Pin to toolbar off with the switch" || finish
toggle_pin "row-on" "text:Pin to toolbar" "${pin_row}"
check "switching Pin to toolbar on with the row" || finish
pinned="$(switch_state)"
close_menu "closed"
check "closing the extensions menu" || finish
expect_puzzle "with Pin to toolbar ${pinned}"

log "== Pin to toolbar: off, then close the menu"
open_menu "menu-2" || { fail "the extensions menu did not open"; finish; }
toggle_pin "row-2" "${pin_row}"
check "switching Pin to toolbar" || finish
pinned="$(switch_state)"
close_menu "closed-2"
check "closing the menu" || finish
expect_puzzle "with Pin to toolbar ${pinned}"

log "== Pin to toolbar: on again, from the menu opened by the app menu"
open_menu "menu-3" || { fail "the extensions menu did not open"; finish; }
check "opening the extensions menu" || finish
toggle_pin "row-3" "${pin_row}"
check "switching Pin to toolbar" || finish
pinned="$(switch_state)"
close_menu "closed-3"
check "closing the menu" || finish
expect_puzzle "with Pin to toolbar ${pinned}"

log "== Pin to toolbar: off and on in quick succession"
open_menu "menu-4" || { fail "the extensions menu did not open"; finish; }
before="$(switch_state)"
if found="$(python3 -I "${ui_tool}" "${last_dump}" "${pin_switch}")"; then
  read -r x y _ <<< "${found}"
  log "Tapping ${pin_switch} twice at ${x} ${y}"
  adb shell "input tap ${x} ${y}; input tap ${x} ${y}"
fi
sleep 5
snap "switched-twice"
check "switching Pin to toolbar twice in quick succession" || finish
pinned="$(switch_state)"
log "The switch went from ${before} to ${pinned} after two quick taps"
close_menu "closed-4"
check "closing the menu" || finish
expect_puzzle "with Pin to toolbar ${pinned}"

log "== Swiping left on the address bar of the last tab"
tabs="$(tab_count)"
log "Opening ${test_url}?last-tab in a new tab, after ${tabs:-?} tabs"
adb shell am start -a android.intent.action.VIEW -d "${test_url}?last-tab" \
  -p "${pkg}" > /dev/null
if [[ -z "${tabs}" ]] || ! wait_for_tabs "$((tabs + 1))" "last-tab"; then
  fail "could not open a page in a new last tab"
  finish
fi
tabs="$(tab_count)"
swipe_toolbar left "swiped-left-on-last-tab"
check "swiping left on the last tab" || finish
if [[ "$(tab_count)" == "$((tabs + 1))" ]] && has "id:ntp_content" "id:search_box"; then
  log "OK: the swipe opened a new tab with the New Tab page"
  log "== The address bar on the New Tab page"
  check_ntp_address_bar "new-tab-tip-dismissed"
else
  fail "swiping left on the last tab should open a new tab," \
    "${tabs} -> $(tab_count) tabs"
  diagnose_swipe
fi
tabs="$(tab_count)"

log "== Swiping right and left again only switches tabs"
swipe_toolbar right "swiped-right"
check "swiping right" || finish
if [[ "$(tab_count)" == "${tabs}" ]] && ! has "id:ntp_content" &&
    [[ "$(url_text)" == *last-tab* ]]; then
  log "OK: swiping right went back to the page"
else
  fail "swiping right should go back to the page, with ${tabs} tabs," \
    "not $(tab_count), at '$(url_text)'"
  diagnose_swipe
fi
swipe_toolbar left "swiped-left-again"
check "swiping left again" || finish
if [[ "$(tab_count)" == "${tabs}" ]] && has "id:ntp_content" "id:search_box"; then
  log "OK: swiping left went to the New Tab page again, without a new tab"
  check_ntp_address_bar "ntp-again-tip-dismissed"
else
  fail "swiping left should go to the New Tab page, with ${tabs} tabs;" \
    "found $(tab_count) tabs, at '$(url_text)'"
  diagnose_swipe
fi

log "== New Tab page shortcuts"
dismiss_ntp_tip "ntp-tip-dismissed"
if ! has "id:ntp_content"; then
  fail "no New Tab page to check the shortcuts on, at '$(url_text)'"
elif wait_for 30 "ntp-shortcuts" "id:tile_view_title"; then
  show_tiles "ntp-shortcuts-shown"
  check_tile_grid
else
  fail "the New Tab page shows no shortcuts"
fi
check "showing the New Tab page shortcuts" || finish

if [[ -z "${launcher}" ]]; then
  fail "Android found no launcher activity in Zinc"
  finish
fi

log "== Starting from the launcher with the default settings"
adb shell am start -a android.intent.action.VIEW -d "${test_url}?last-page" \
  -p "${pkg}" > /dev/null
for i in 1 2 3 4 5 6; do
  sleep 5
  snap "last-page-${i}"
  [[ "$(url_text)" == *last-page* ]] && break
done
[[ "$(url_text)" == *last-page* ]] || fail "could not open ${test_url}?last-page"
cold_starts "starts-with-last-page" 5
last_page_median="${cold_start_median}"
check "starting Zinc from the launcher" || finish
if [[ "$(url_text)" == *last-page* ]] && ! has "id:ntp_content"; then
  log "OK: Zinc showed the last page again"
else
  fail "Zinc should show the last page again after a start from the" \
    "launcher, not '$(url_text)'"
fi

log "== Settings > Performance"
if ! open_performance "performance"; then
  check "opening Settings > Performance" || finish
  fail "could not open Settings > Performance"
  finish
fi
check "opening Settings > Performance" || finish
collect_switches "performance" "Faster startup" "Lighter tab restore" \
  "Open to a new tab" "Connect early" "Discover feed"
for row in "Faster startup:on" "Lighter tab restore:on" \
    "Open to a new tab:off" "Connect early:on" "Discover feed:off"; do
  title="${row%:*}"
  want="${row##*:}"
  shown="${switches[${title}]:-}"
  if [[ "${shown}" == "${want}" ]]; then
    log "OK: '${title}' is ${shown} at first"
  else
    fail "'${title}' should be ${want} at first, not ${shown:-missing}"
  fi
done
if show_row "performance-up" down "Open to a new tab" switch &&
    tap "text:Open to a new tab"; then
  sleep 3
  snap "open-to-new-tab-on"
  shown="$(python3 -I "${ui_tool}" --switch "${last_dump}" \
    "text:Open to a new tab")"
  [[ "${shown}" == on ]] ||
    fail "'Open to a new tab' should be on after a tap, not ${shown:-missing}"
else
  fail "could not tap 'Open to a new tab'"
fi
check "turning Open to a new tab on" || finish

log "== Restart Zinc"
if show_row "performance-down" up "Restart Zinc" && tap "text:Restart Zinc"; then
  sleep 3
  snap "restart-dialog"
  if has "text:Restart Zinc?" &&
      tap "text:Restart" "text:RESTART" "id:button1"; then
    if wait_for 60 "restarted" "${app_menu}"; then
      log "OK: Zinc restarted"
      dismiss_promo "restarted-promo"
    else
      fail "Zinc did not come back after Restart Zinc"
    fi
  else
    fail "Restart Zinc did not ask to restart"
  fi
else
  fail "could not tap Restart Zinc"
fi
check "restarting Zinc" || finish

log "== Starting from the launcher with Open to a new tab on"
cold_starts "first-start-with-open-to-new-tab" 1
check "starting Zinc from the launcher" || finish
if has "id:ntp_content" ||
    wait_for 20 "open-to-new-tab-ntp" "id:ntp_content"; then
  log "OK: Zinc started on a New Tab page"
else
  fail "Zinc should start on a New Tab page with Open to a new tab on," \
    "not on '$(url_text)'"
fi
cold_starts "starts-with-open-to-new-tab" 5
check "starting Zinc from the launcher" || finish
# These starts restore the New Tab page that the start before opened. With
# the address bar at the bottom, the toolbar stays where it is when the page
# appears, so Zinc must not hold its first frame until the page is ready:
# held, these starts took about twice as long as those on the last page.
ntp_median="${cold_start_median}"
if [[ "${ntp_median}" =~ ^[0-9]+$ && "${last_page_median}" =~ ^[0-9]+$ ]]; then
  if ((ntp_median * 2 > last_page_median * 3)); then
    fail "starts on a New Tab page took ${ntp_median} ms to the first frame" \
      "(median), over 1.5 times the ${last_page_median} ms of starts on the" \
      "last page: Zinc should not wait for the New Tab page before drawing"
  else
    log "OK: starts on a New Tab page show the first frame about as soon as" \
      "starts on the last page (median ${ntp_median} ms, against" \
      "${last_page_median} ms)"
  fi
else
  fail "could not compare the start-up times (medians: '${ntp_median}'" \
    "and '${last_page_median}' ms)"
fi

log "== Open with lists when the default browser changes"
previous_browser="$(role_holder)"
log "Default browser: ${previous_browser:-none}"
if [[ -n "${previous_browser}" && "${previous_browser}" != "${pkg}" ]]; then
  # Zinc has checked the default browser at each start: it must have kept
  # its entry.
  offers_zinc "a web link after Zinc ran" "${alias_entry}" \
    -d "https://example.com/"
  # Picking Zinc from such a list must open the link in Zinc.
  picks_zinc "a web link" "open-with"
  picks_zinc "a download link typed application/zip" "open-with-zip" \
    -t application/zip
fi
adb shell am force-stop "${pkg}"
adb shell cmd role add-role-holder "${browser_role}" "${pkg}" > /dev/null 2>&1
if [[ "$(role_holder)" == "${pkg}" ]]; then
  log "Zinc is the default browser"
  # Zinc has not checked yet, so its Open with entry may still be on: links
  # must open in Zinc all the same, also for an app that resolves a link
  # without flags, as androidx.browser does to find the browser to use for
  # Custom Tabs.
  log "Zinc's entries for a web link before it starts:" \
    "$(zinc_entries -d "https://example.com/" | paste -sd ' ' -)"
  opens_in "a link" "${browser_entry}" "${open_link[@]}"
  opens_in "a link resolved without flags" "${browser_entry}" \
    -a android.intent.action.VIEW -d "http://"
  adb shell am start -W -a android.intent.action.MAIN \
    -c android.intent.category.LAUNCHER -n "${launcher}" > /dev/null
  sleep 10
  snap "started-as-default-browser"
  check "starting Zinc as the default browser" || finish
  wait_offers_zinc 90 "a web link with Zinc as the default browser" \
    "${browser_entry}" -d "https://example.com/"
  opens_in "a link" "${browser_entry}" "${open_link[@]}"

  # Hand the default back while Zinc is in the background, then bring Zinc
  # back to the foreground, where it checks again.
  adb shell input keyevent KEYCODE_HOME
  sleep 3
  if [[ -n "${previous_browser}" ]]; then
    adb shell cmd role add-role-holder "${browser_role}" \
      "${previous_browser}" > /dev/null 2>&1
  else
    adb shell cmd role clear-role-holders "${browser_role}" > /dev/null 2>&1
  fi
  log "Default browser: $(role_holder)"
  adb shell am start -W -a android.intent.action.MAIN \
    -c android.intent.category.LAUNCHER -n "${launcher}" > /dev/null
  sleep 5
  snap "back-in-front"
  dismiss_promo "back-in-front-promo"
  check "bringing Zinc back to the foreground" || finish
  if [[ -n "${previous_browser}" && "${previous_browser}" != "${pkg}" &&
      "$(role_holder)" == "${previous_browser}" ]]; then
    wait_offers_zinc 90 \
      "a web link with ${previous_browser} as the default browser again" \
      "${alias_entry}" -d "https://example.com/"
    opens_in "a link" "${previous_browser}" "${open_link[@]}"
  elif [[ -z "$(role_holder)" ]]; then
    wait_offers_zinc 90 "a web link with no default browser" \
      "${browser_entry}" -d "https://example.com/"
  else
    fail "could not make ${previous_browser:-no app} the default browser" \
      "again (default: $(role_holder))"
  fi
else
  fail "could not make Zinc the default browser (default:" \
    "$(role_holder))"
fi

finish
