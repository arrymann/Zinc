#!/usr/bin/env python3
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Finds views in a `uiautomator dump`, for scripts/ci/device_smoke_test.sh.

Usage: device_ui.py DUMP.xml SELECTOR [SELECTOR...]
       device_ui.py --bounds DUMP.xml SELECTOR [SELECTOR...]
       device_ui.py --attr ATTRIBUTE DUMP.xml SELECTOR [SELECTOR...]
       device_ui.py --switch DUMP.xml SELECTOR [SELECTOR...]
       device_ui.py --grid DUMP.xml SELECTOR
       device_ui.py --summary DUMP.xml

Each SELECTOR is `id:<name>`, `text:<text>` or `desc:<content-desc>` (exact,
case-sensitive matches; a text or description also matches its first line,
such as "Dark Reader" for a toolbar icon described as "Dark Reader\\nHas access
to this site"). `id:` compares only the name after "id/", because the
package part of a resource id depends on how the APK was built. The selectors
are tried in order and the first visible match wins.

By default, prints "X Y SELECTOR" (the center of the view and the selector
that matched). --bounds prints "LEFT TOP RIGHT BOTTOM" instead, and --attr
the value of an attribute such as content-desc, on one line. --switch prints
"on" or "off" for the switch in the same row as the match, such as a Settings
switch found by its title: the first checkable view inside the match's
nearest clickable ancestor (or the match itself, if clickable). These exit 1
if nothing matches (--switch also if the row has no visible switch).

--grid looks at all visible matches, groups them into rows by their top edge,
and prints "cells=N rows=R per_row=A,B,... names=X|Y|..." (names are the
texts or descriptions of the matches, in order).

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
# Views whose top edges differ by at most this many pixels are in one row.
_ROW_TOLERANCE_PX = 8


def _short_id(resource_id):
    return resource_id.rpartition('/')[2]


def _bounds(node):
    """Returns (left, top, right, bottom) of a visible node, else None."""
    match = _BOUNDS.fullmatch(node.get('bounds', ''))
    if not match:
        return None
    x1, y1, x2, y2 = (int(v) for v in match.groups())
    if x2 <= x1 or y2 <= y1:
        return None
    return x1, y1, x2, y2


def _center(node):
    bounds = _bounds(node)
    if not bounds:
        return None
    x1, y1, x2, y2 = bounds
    return (x1 + x2) // 2, (y1 + y2) // 2


def _parse_selector(selector):
    kind, _, value = selector.partition(':')
    if kind not in _ATTRS:
        raise ValueError(f'unknown selector {selector!r}')
    return kind, value


def _matches(node, kind, value):
    if kind == 'id':
        resource_id = node.get('resource-id') or ''
        return bool(resource_id) and _short_id(resource_id) == _short_id(value)
    actual = node.get(_ATTRS[kind]) or ''
    return actual == value or actual.split('\n', 1)[0] == value


def find_node(root, selectors):
    """Returns (node, selector) for the first visible match, else None."""
    for selector in selectors:
        kind, value = _parse_selector(selector)
        for node in root.iter('node'):
            if _matches(node, kind, value) and _bounds(node):
                return node, selector
    return None


def switch_state(root, selectors):
    """Returns 'on' or 'off' for the switch in the row of the first visible
    match: the first visible checkable view inside the match's nearest
    clickable ancestor, the match included. Returns None without one."""
    found = find_node(root, selectors)
    if not found:
        return None
    parents = {child: parent for parent in root.iter() for child in parent}
    row = found[0]
    while row is not None and row.get('clickable') != 'true':
        row = parents.get(row)
    if row is None:
        return None
    for node in row.iter('node'):
        if node.get('checkable') == 'true' and _bounds(node):
            return 'on' if node.get('checked') == 'true' else 'off'
    return None


def _one_line(value):
    return ' '.join((value or '').split())


def grid(root, selector):
    """Describes how the visible matches of `selector` fall into rows."""
    kind, value = _parse_selector(selector)
    cells = []
    for node in root.iter('node'):
        bounds = _bounds(node)
        if bounds and _matches(node, kind, value):
            name = _one_line(node.get('text')) or _one_line(node.get('content-desc'))
            cells.append((bounds[1], bounds[0], name))
    cells.sort()
    rows = []
    for top, left, name in cells:
        if rows and top - rows[-1][0] <= _ROW_TOLERANCE_PX:
            rows[-1][1].append((left, name))
        else:
            rows.append((top, [(left, name)]))
    names = [name for _, row in rows for _, name in sorted(row)]
    per_row = ','.join(str(len(row)) for _, row in rows)
    return (f'cells={len(cells)} rows={len(rows)} per_row={per_row or 0} '
            f'names={"|".join(names)}')


def _describe(node):
    items = []
    for attr, prefix in (('text', ''), ('content-desc', 'desc:')):
        value = _one_line(node.get(attr))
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
            if child.get('package') != _SYSTEM_UI and _bounds(child):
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
    args = argv[1:]
    if len(args) == 2 and args[0] == '--summary':
        try:
            print(summary(ET.parse(args[1]).getroot()))
        except (OSError, ET.ParseError) as e:
            print(f'(no UI dump: {e})')
        return 0

    mode = 'center'
    attribute = None
    if args and args[0] in ('--bounds', '--grid', '--switch'):
        mode = args.pop(0)[2:]
    elif args and args[0] == '--attr' and len(args) > 1:
        mode = 'attr'
        args.pop(0)
        attribute = args.pop(0)
    if len(args) < 2 or (mode == 'grid' and len(args) != 2):
        print(__doc__, file=sys.stderr)
        return 2
    dump, selectors = args[0], args[1:]
    try:
        root = ET.parse(dump).getroot()
    except (OSError, ET.ParseError) as e:
        print(f'cannot read {dump}: {e}', file=sys.stderr)
        return 1
    try:
        if mode == 'grid':
            print(grid(root, selectors[0]))
            return 0
        if mode == 'switch':
            state = switch_state(root, selectors)
            if state is None:
                return 1
            print(state)
            return 0
        found = find_node(root, selectors)
    except ValueError as e:
        print(e, file=sys.stderr)
        return 2
    if not found:
        return 1
    node, selector = found
    if mode == 'bounds':
        print(*_bounds(node))
    elif mode == 'attr':
        print(_one_line(node.get(attribute)))
    else:
        print(*_center(node), selector)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
