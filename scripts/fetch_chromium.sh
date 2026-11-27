#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Checks out the Chromium version Zinc is pinned to (see CHROMIUM_VERSION)
# together with its Android dependencies, without history: only that
# release is downloaded.
#
# Requirements: Linux x86-64, depot_tools on PATH, ~100 GB free disk space.
# Usage: scripts/fetch_chromium.sh [--no-install-deps]
#
# Re-running it resets src/ to the pinned release, discarding Zinc commits
# (scripts/apply_patches.sh re-creates them).

source "$(dirname "$0")/common.sh"

install_deps=1
[[ "${1:-}" == "--no-install-deps" ]] && install_deps=0

require_command gclient "Install depot_tools: https://chromium.googlesource.com/chromium/tools/depot_tools.git"

mkdir -p "${ZINC_CHROMIUM_DIR}"
cd "${ZINC_CHROMIUM_DIR}"

if [[ ! -f .gclient ]]; then
  cat > .gclient <<'GCLIENT'
solutions = [
  {
    "name": "src",
    "url": "https://chromium.googlesource.com/chromium/src.git",
    "managed": False,
    "custom_deps": {},
    "custom_vars": {},
  },
]
target_os = ["android"]
GCLIENT
fi
grep -q "target_os.*android" .gclient ||
  die ".gclient in ${ZINC_CHROMIUM_DIR} does not target Android"

if [[ ! -d src/.git ]]; then
  git init -q src
  git -C src remote add origin https://chromium.googlesource.com/chromium/src.git
fi

log "Fetching Chromium ${CHROMIUM_VERSION}"
git -C src fetch --depth=1 --no-tags origin \
  "+refs/tags/${CHROMIUM_VERSION}:refs/tags/${CHROMIUM_VERSION}"
git -C src am --abort >/dev/null 2>&1 || true
git -C src checkout --quiet --force --detach "${CHROMIUM_VERSION}"

log "Syncing dependencies (this takes a while)"
gclient sync --nohooks --no-history -D --force --reset

if [[ "${install_deps}" == 1 ]]; then
  log "Installing build dependencies (needs sudo)"
  ./src/build/install-build-deps.sh --android --no-prompt
fi

log "Running hooks"
gclient runhooks

log "Done. Next: scripts/apply_patches.sh"
