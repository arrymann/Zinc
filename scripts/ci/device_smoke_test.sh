#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Smoke-tests a Zinc APK on a running emulator or device: installs it, gets
# through the first-run screens, opens a web page, and then works the
# extensions menu's "Pin to toolbar" row: off with the switch itself, back on
# with the row, off again and closing the menu, on again from the app menu,
# and off and on in quick succession. The extensions menu is opened with the
# puzzle button when the toolbar has room for it, and from
# ⋮ > Extensions > Open extensions menu otherwise. Saves a screenshot and a UI
# dump of every step, plus logcat, to OUT_DIR, and fails if Zinc crashed or a
# step did not do what it should.
#
# Usage: scripts/ci/device_smoke_test.sh APK_DIR OUT_DIR

set -uo pipefail

apk_dir="${1:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
out="${2:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
pkg="app.zinc.browser"
test_url="https://example.com/"
ui_tool="$(cd "$(dirname "$0")/../../tools" && pwd)/device_ui.py"
mkdir -p "${out}"

puzzle="id:extensions_menu_button"
app_menu="id:menu_button"
pin_row="id:extensions_menu_pin_menu_icon_button"
pin_switch="id:extensions_menu_button_pinning_toggle"
menu_close="id:extensions_menu_close_button"

step=0
last_dump=""
last_summary=""
failures=0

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
# what is on the screen.
snap() {
  step=$((step + 1))
  local base summary
  base="$(printf '%02d' "${step}")-$1"
  adb exec-out screencap -p > "${out}/${base}.png" 2> /dev/null
  last_dump="${out}/${base}.xml"
  dump_ui "${last_dump}"
  summary="$(python3 -I "${ui_tool}" --summary "${last_dump}")"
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

# expect_switch on|off WHEN: checks the state the menu's switch shows.
expect_switch() {
  if [[ "${last_summary}" == *"#${pin_switch#id:}[$1]"* ]]; then
    log "OK: the switch shows ${1} ${2}"
  else
    fail "the switch should show ${1} ${2}"
  fi
}

# expect_puzzle yes|no WHEN: checks whether the toolbar shows the puzzle
# button.
expect_puzzle() {
  local shown=no
  has "${puzzle}" && shown=yes
  if [[ "${shown}" == "$1" ]]; then
    log "OK: puzzle button shown: ${shown} ${2}"
  else
    fail "puzzle button shown: ${shown}, expected ${1} ${2}"
  fi
}

# open_menu NAME: opens the extensions menu, with the puzzle button when the
# toolbar shows it and from ⋮ > Extensions otherwise. Succeeds if the menu
# shows the "Pin to toolbar" row.
open_menu() {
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

# scroll_up SELECTOR: swipes the content of the matching view up.
scroll_up() {
  local found x y
  found="$(python3 -I "${ui_tool}" "${last_dump}" "$1")" || return 1
  read -r x y _ <<< "${found}"
  adb shell input swipe "${x}" "$((y + 100))" "${x}" "$((y - 100))" 300
  sleep 2
}

# close_menu NAME: closes the extensions menu with its close button.
close_menu() {
  tap "${menu_close}" || adb shell input keyevent KEYCODE_BACK
  sleep 4
  snap "$1"
}

adb wait-for-device
log "Device ABIs: $(adb shell getprop ro.product.cpu.abilist)"
log "Display: $(adb shell wm size | tr -d '\r' | tail -n 1)," \
  "$(adb shell wm density | tr -d '\r' | tail -n 1)"

apk="$(ls "${apk_dir}"/*.apk | head -n 1)"
log "Installing ${apk}"
adb install -r -g "${apk}" 2>&1 | tee "${out}/install.txt"
if ! adb shell pm path "${pkg}" > /dev/null; then
  fail "the APK did not install"
  finish
fi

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

room=no
if has "${puzzle}"; then
  room=yes
  log "The toolbar shows the puzzle button"
else
  log "The toolbar has no room for the puzzle button"
fi

log "== Switching Pin to toolbar off with the switch itself"
open_menu "menu" || { fail "the extensions menu did not open"; finish; }
check "opening the extensions menu" || finish
expect_switch on "when the menu opens"
tap "${pin_switch}" "${pin_row}" || fail "no Pin to toolbar switch"
sleep 5
snap "switched-off"
check "switching Pin to toolbar off" || finish
expect_switch off "after switching it off"

log "== Switching Pin to toolbar back on with the row"
if ! has "${pin_row}"; then
  log "The menu closed; opening it again"
  open_menu "menu-again" || { fail "the extensions menu did not reopen"; finish; }
fi
tap "text:Pin to toolbar" "${pin_row}" || fail "no Pin to toolbar row"
sleep 5
snap "switched-on"
check "switching Pin to toolbar on" || finish
expect_switch on "after switching it back on"
close_menu "closed"
check "closing the extensions menu" || finish
expect_puzzle "${room}" "with Pin to toolbar on"

log "== Switching Pin to toolbar off and closing the menu"
open_menu "menu-2" || { fail "the extensions menu did not open"; finish; }
tap "${pin_row}" || fail "no Pin to toolbar row"
sleep 4
snap "switched-off-2"
check "switching Pin to toolbar off again" || finish
close_menu "closed-2"
check "closing the menu with Pin to toolbar off" || finish
expect_puzzle no "with Pin to toolbar off"

log "== Switching Pin to toolbar on from the app menu"
open_menu "menu-3" || { fail "the extensions menu did not open from ⋮"; finish; }
check "opening the extensions menu from the app menu" || finish
expect_switch off "while unpinned"
tap "${pin_row}" || fail "no Pin to toolbar row"
sleep 4
snap "switched-on-3"
check "switching Pin to toolbar on from the app menu" || finish
expect_switch on "after switching it on from the app menu"
close_menu "closed-3"
check "closing the menu opened from the app menu" || finish
expect_puzzle "${room}" "with Pin to toolbar on again"

log "== Switching Pin to toolbar off and on in quick succession"
open_menu "menu-4" || { fail "the extensions menu did not open"; finish; }
if found="$(python3 -I "${ui_tool}" "${last_dump}" "${pin_switch}")"; then
  read -r x y _ <<< "${found}"
  adb shell "input tap ${x} ${y}; input tap ${x} ${y}"
fi
sleep 5
snap "switched-twice"
check "switching Pin to toolbar off and on quickly" || finish
expect_switch on "after switching it off and on"
close_menu "closed-4"
check "closing the menu" || finish

finish
