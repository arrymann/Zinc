#!/usr/bin/env python3
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Finds a view in a `uiautomator dump` and prints the center of its bounds.

Used by scripts/ci/device_smoke_test.sh to drive Zinc on an emulator.

Usage: device_ui.py DUMP.xml SELECTOR [SELECTOR...]
       device_ui.py --summary DUMP.xml

Each SELECTOR is `id:<name>`, `text:<text>` or `desc:<content-desc>` (exact,
case-sensitive matches; a text or description also matches its first line,
such as "Dark Reader" for a toolbar icon described as "Dark Reader\nHas access
to this site"). `id:` compares only the name after "id/", because the
package part of a resource id depends on how the APK was built. The selectors
are tried in order and the first visible match wins. Prints "X Y SELECTOR"
(the center of the view and the selector that matched) and exits 0, or exits 1
if nothing matches.

--summary prints one line listing the texts, descriptions and short resource
ids of the visible views (switches with their state, e.g. "#name[on]"), to
show in a CI log what is on the screen. Web page content comes last and is
cut short; the status and navigation bars are left out.
"""

import re
import sys
import xml.etree.ElementTree as ET

_BOUNDS = re.compile(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')
_ATTRS = {'id': 'resource-id', 'text': 'text', 'desc': 'content-desc'}
_SYSTEM_UI = 'com.android.systemui'
_WEB_VIEW = 'android.webkit.WebView'
_WEB_ITEMS = 30


def _short_id(resource_id):
    return resource_id.rpartition('/')[2]


def _center(node):
    match = _BOUNDS.fullmatch(node.get('bounds', ''))
    if not match:
        return None
    x1, y1, x2, y2 = (int(v) for v in match.groups())
    if x2 <= x1 or y2 <= y1:
        return None
    return (x1 + x2) // 2, (y1 + y2) // 2


def _matches(node, kind, value):
    if kind == 'id':
        resource_id = node.get('resource-id') or ''
        return bool(resource_id) and _short_id(resource_id) == _short_id(value)
    actual = node.get(_ATTRS[kind]) or ''
    return actual == value or actual.split('\n', 1)[0] == value


def find(root, selector):
    kind, _, value = selector.partition(':')
    if kind not in _ATTRS:
        raise ValueError(f'unknown selector {selector!r}')
    for node in root.iter('node'):
        if _matches(node, kind, value):
            center = _center(node)
            if center:
                return center
    return None


def _describe(node):
    items = []
    for attr, prefix in (('text', ''), ('content-desc', 'desc:')):
        value = ' '.join((node.get(attr) or '').split())
        if value:
            items.append(prefix + value[:40])
    resource_id = node.get('resource-id') or ''
    if resource_id:
        item = '#' + _short_id(resource_id)
        if node.get('checkable') == 'true':
            item += '[on]' if node.get('checked') == 'true' else '[off]'
        items.append(item)
    return items


def _unique(items):
    seen = set()
    return [i for i in items if not (i in seen or seen.add(i))]


def summary(root):
    app_items, web_items = [], []

    def visit(element, in_web):
        for child in element:
            if child.tag != 'node':
                visit(child, in_web)
                continue
            if child.get('package') != _SYSTEM_UI and _center(child):
                (web_items if in_web else app_items).extend(_describe(child))
            visit(child, in_web or child.get('class') == _WEB_VIEW)

    visit(root, False)
    text = ' | '.join(_unique(app_items)) or '(nothing visible)'
    web_items = _unique(web_items)
    if web_items:
        text += ' || page: ' + ' | '.join(web_items[:_WEB_ITEMS])
        if len(web_items) > _WEB_ITEMS:
            text += f' | ... {len(web_items) - _WEB_ITEMS} more'
    return text


def main(argv):
    if len(argv) == 3 and argv[1] == '--summary':
        try:
            print(summary(ET.parse(argv[2]).getroot()))
        except (OSError, ET.ParseError) as e:
            print(f'(no UI dump: {e})')
        return 0
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        root = ET.parse(argv[1]).getroot()
    except (OSError, ET.ParseError) as e:
        print(f'cannot read {argv[1]}: {e}', file=sys.stderr)
        return 1
    for selector in argv[2:]:
        try:
            center = find(root, selector)
        except ValueError as e:
            print(e, file=sys.stderr)
            return 2
        if center:
            print(*center, selector)
            return 0
    return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
