#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Sets the modification time of every file in a Chromium checkout (except the
# build output under out/) to a fixed date in the past.
#
# The CI build runs in several jobs. Each job checks the sources out afresh,
# so without this every source file would be newer than the objects carried
# over from the previous job, and ninja would rebuild everything. With all
# sources at the same old date, the carried-over outputs stay up to date.
#
# Usage: normalize_mtimes.sh CHROMIUM_SRC

set -euo pipefail

src="${1:?usage: normalize_mtimes.sh CHROMIUM_SRC}"
# 2000-01-01T00:00:00Z
find "${src}" -path "${src}/out" -prune -o -print0 |
  xargs -0 -r touch -h -d @946684800
