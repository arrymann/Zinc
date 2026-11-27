#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Packs CHROMIUM_SRC/out into zstd-compressed tar parts under DEST, keeping
# timestamps with nanosecond precision so ninja can pick up where it stopped.
#
# Usage: save_out.sh CHROMIUM_SRC DEST

set -euo pipefail

src="${1:?usage: save_out.sh CHROMIUM_SRC DEST}"
dest="${2:?usage: save_out.sh CHROMIUM_SRC DEST}"
mkdir -p "${dest}"
rm -f "${dest}"/out.tar.zst.part-*
tar -C "${src}" --format=posix -cf - out |
  zstd -q -T0 -3 |
  split -b 1900M - "${dest}/out.tar.zst.part-"
du -sh "${dest}"
