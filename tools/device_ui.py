#!/usr/bin/env python3
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Finds a view in a `uiautomator dump` and prints the center of its bounds.

Used by scripts/ci/device_smoke_test.sh to drive Zinc on an emulator.

Usage: device_ui.py DUMP.xml SELECTOR [SELECTOR...]

Each SELECTOR is `id:<resource-id>`, `text:<text>` or `desc:<content-desc>`
(exact, case-sensitive matches). The selectors are tried in order and the
first visible match wins. Prints "X Y" and exits 0, or exits 1 if nothing
matches.
"""

import re
import sys
import xml.etree.ElementTree as ET

_BOUNDS = re.compile(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')
_ATTRS = {'id': 'resource-id', 'text': 'text', 'desc': 'content-desc'}


def find(root, selector):
    kind, _, value = selector.partition(':')
    attr = _ATTRS[kind]
    for node in root.iter('node'):
        if node.get(attr) != value:
            continue
        match = _BOUNDS.fullmatch(node.get('bounds', ''))
        if not match:
            continue
        x1, y1, x2, y2 = (int(v) for v in match.groups())
        if x2 <= x1 or y2 <= y1:
            continue
        return (x1 + x2) // 2, (y1 + y2) // 2
    return None


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        root = ET.parse(argv[1]).getroot()
    except (OSError, ET.ParseError) as e:
        print(f'cannot read {argv[1]}: {e}', file=sys.stderr)
        return 1
    for selector in argv[2:]:
        center = find(root, selector)
        if center:
            print(*center)
            return 0
    return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
