#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Smoke-tests a Zinc APK on a running emulator or device: installs it, gets
# through the first-run screens, opens the extensions menu, switches "Pin to
# toolbar" off and back on, and reopens the menu from the app menu. Saves a
# screenshot and a UI dump of every step, plus logcat, to OUT_DIR, and fails if
# Zinc crashed or a step could not be completed.
#
# Usage: scripts/ci/device_smoke_test.sh APK_DIR OUT_DIR

set -uo pipefail

apk_dir="${1:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
out="${2:?usage: device_smoke_test.sh APK_DIR OUT_DIR}"
pkg="app.zinc.browser"
ui_tool="$(cd "$(dirname "$0")/../../tools" && pwd)/device_ui.py"
mkdir -p "${out}"

step=0
last_dump=""
failures=0

log() { echo "[smoke] $*"; }

# snap NAME: saves a screenshot and a UI dump as NN-NAME.png/.xml.
snap() {
  step=$((step + 1))
  local base
  base="$(printf '%02d' "${step}")-$1"
  adb exec-out screencap -p > "${out}/${base}.png" 2> /dev/null
  adb shell uiautomator dump /sdcard/zinc_ui.xml > /dev/null 2>&1
  adb exec-out cat /sdcard/zinc_ui.xml > "${out}/${base}.xml" 2> /dev/null
  last_dump="${out}/${base}.xml"
  log "Screen ${base}: $(python3 -I "${ui_tool}" --summary "${last_dump}")"
}

# has SELECTOR...: whether the last UI dump has a matching view.
has() {
  python3 -I "${ui_tool}" "${last_dump}" "$@" > /dev/null
}

# tap SELECTOR...: taps the first view of the last UI dump that matches.
tap() {
  local xy
  xy="$(python3 -I "${ui_tool}" "${last_dump}" "$@")" || return 1
  log "Tapping $1 (or a fallback) at ${xy}"
  # shellcheck disable=SC2086 # "X Y" must split into two arguments.
  adb shell input tap ${xy}
}

# crashed: whether Zinc crashed since logcat was cleared.
crashed() {
  adb logcat -d -b crash > "${out}/crash.txt" 2> /dev/null
  grep -q "${pkg}" "${out}/crash.txt"
}

# check NAME: records a failure if Zinc crashed or is no longer running.
check() {
  if crashed; then
    log "FAIL: Zinc crashed during: $1"
    failures=$((failures + 1))
    return 1
  fi
  if ! adb shell pidof "${pkg}" > /dev/null; then
    log "FAIL: Zinc is not running after: $1"
    failures=$((failures + 1))
    return 1
  fi
  log "OK: $1"
}

finish() {
  adb logcat -d > "${out}/logcat.txt" 2> /dev/null
  adb logcat -d -b crash > "${out}/crash.txt" 2> /dev/null
  if [[ -s "${out}/crash.txt" ]]; then
    log "Crash buffer:"
    cat "${out}/crash.txt"
  fi
  log "${failures} failure(s)"
  [[ "${failures}" == 0 ]]
  exit
}

adb wait-for-device
log "Device ABIs: $(adb shell getprop ro.product.cpu.abilist)"

apk="$(ls "${apk_dir}"/*.apk | head -n 1)"
log "Installing ${apk}"
adb install -r -g "${apk}" 2>&1 | tee "${out}/install.txt"
if ! adb shell pm path "${pkg}" > /dev/null; then
  log "FAIL: the APK did not install"
  failures=1
  finish
fi

adb logcat -c
adb logcat -b crash -c
log "Starting Zinc"
adb shell monkey -p "${pkg}" -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1

# Get through the first-run screens until the toolbar shows the extensions
# button. Zinc runs translated from arm64 on an x86-64 emulator, so give it
# time.
menu_button="id:${pkg}:id/extensions_menu_button"
reached=0
for i in $(seq 1 36); do
  sleep 5
  snap "start-${i}"
  if has "${menu_button}"; then
    reached=1
    break
  fi
  tap "id:${pkg}:id/signin_fre_continue_button" \
    "id:${pkg}:id/signin_fre_dismiss_button" \
    "text:Accept & continue" "text:Continue" "text:Use without an account" \
    "text:No thanks" "text:No, thanks" "text:Not now" "text:Got it" \
    "text:Skip" "text:Done" || true
  crashed && break
done
if [[ "${reached}" != 1 ]]; then
  check "start-up"
  log "FAIL: never reached the browser toolbar"
  failures=$((failures + 1))
  finish
fi
check "start-up" || finish

pin_row="id:${pkg}:id/extensions_menu_pin_menu_icon_button"

log "Opening the extensions menu"
tap "${menu_button}"
sleep 5
snap "menu-open"
check "opening the extensions menu" || finish

log "Switching Pin to toolbar off"
if tap "${pin_row}" "text:Pin to toolbar"; then
  sleep 6
  snap "unpinned"
  check "switching Pin to toolbar off" || finish
else
  log "FAIL: no Pin to toolbar row in the menu"
  failures=$((failures + 1))
fi

log "Switching Pin to toolbar back on"
snap "before-repin"
if tap "${pin_row}" "text:Pin to toolbar"; then
  sleep 6
  snap "repinned"
  check "switching Pin to toolbar on" || finish
else
  log "FAIL: no Pin to toolbar row to switch back on"
  failures=$((failures + 1))
fi

log "Closing the menu"
adb shell input keyevent KEYCODE_BACK
sleep 3
snap "menu-closed"
check "closing the extensions menu" || finish

log "Switching Pin to toolbar off and closing the menu"
snap "before-second-unpin"
if tap "${menu_button}"; then
  sleep 5
  snap "menu-reopened"
  if tap "${pin_row}" "text:Pin to toolbar"; then
    sleep 4
    adb shell input keyevent KEYCODE_BACK
    sleep 4
    snap "unpinned-and-closed"
    check "unpinning and closing the menu" || finish
  fi
fi

log "Opening the extensions menu from the app menu"
snap "before-app-menu"
if tap "id:${pkg}:id/menu_button" "desc:Customize and control Chromium"; then
  sleep 3
  snap "app-menu"
  if tap "text:Extensions"; then
    sleep 3
    snap "extensions-submenu"
    tap "text:Extensions menu" "text:Open extensions menu" || true
    sleep 5
    snap "menu-from-app-menu"
  fi
  check "opening the extensions menu from the app menu" || finish
fi

finish
