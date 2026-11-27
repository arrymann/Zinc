#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Unpacks build output saved by save_out.sh from STATE into CHROMIUM_SRC/out.
#
# Usage: restore_out.sh STATE CHROMIUM_SRC

set -euo pipefail

state="${1:?usage: restore_out.sh STATE CHROMIUM_SRC}"
src="${2:?usage: restore_out.sh STATE CHROMIUM_SRC}"
shopt -s nullglob
parts=("${state}"/out.tar.zst.part-*)
(( ${#parts[@]} > 0 )) || { echo "No saved build output in ${state}" >&2; exit 1; }
rm -rf "${src}/out"
cat "${parts[@]}" | zstd -q -d | tar -C "${src}" -xf -
du -sh "${src}/out"
