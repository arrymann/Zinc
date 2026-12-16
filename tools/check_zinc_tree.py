#!/usr/bin/env python3
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Sanity checks for a Chromium tree with the Zinc overlay and patches applied.

These catch the mistakes that otherwise only show up deep into a multi-hour
Chromium build:
  * every file a patch adds to a GN/GNI source list exists;
  * every R.string.zinc_* / @string/zinc_* used by Zinc is defined in the
    patched android_chrome_strings.grd;
  * every other zinc_* resource (drawable, layout, xml, dimen, id) used by
    Zinc is defined by an overlay resource;
  * every XML file the overlay adds or a patch touches is well-formed: string
    files (.grd, .grdp), resources and AndroidManifest.xml, which is checked
    as rendered from its Jinja template, as the build does;
  * no Zinc string is defined twice.

Usage: check_zinc_tree.py CHROMIUM_SRC PATCH...
"""

import collections
import os
import re
import sys
import xml.parsers.expat

_ZINC_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_OVERLAY = os.path.join(_ZINC_ROOT, 'overlay')
_GRD = 'chrome/browser/ui/android/strings/android_chrome_strings.grd'

_XML_SUFFIXES = ('.xml', '.grd', '.grdp')

_DIFF_FILE_RE = re.compile(r'^diff --git a/(\S+) b/\S+$')
_GN_STRING_RE = re.compile(r'"([^"$]+\.(?:java|xml|png|gn|gni|cc|h))"')
_RES_REF_RE = re.compile(
    r'(?:R\.(string|drawable|layout|xml|dimen|id)\.|@(string|drawable|layout|xml|dimen|id)/)'
    r'(zinc_[a-z0-9_]+)')


def _added_gn_paths(patch_paths):
    """Yields (gn_file, referenced_path) for every path added to a GN file."""
    for patch_path in patch_paths:
        current = None
        with open(patch_path, encoding='utf-8') as f:
            for line in f:
                match = _DIFF_FILE_RE.match(line.rstrip('\n'))
                if match:
                    current = match.group(1)
                    continue
                if not current or not current.endswith(('.gn', '.gni')):
                    continue
                if line.startswith('+') and not line.startswith('+++'):
                    for ref in _GN_STRING_RE.findall(line):
                        yield current, ref


def _resolve(src, gn_file, ref):
    if ref.startswith('//'):
        return os.path.join(src, ref[2:])
    return os.path.join(src, os.path.dirname(gn_file), ref)


def _overlay_files(*suffixes):
    for root, _, files in os.walk(_OVERLAY):
        for name in files:
            if name.endswith(suffixes):
                yield os.path.join(root, name)


def _patched_paths(patch_paths):
    """Returns the paths the patches touch, in order, without repeats."""
    paths = {}
    for patch_path in patch_paths:
        with open(patch_path, encoding='utf-8') as f:
            for line in f:
                match = _DIFF_FILE_RE.match(line.rstrip('\n'))
                if match:
                    paths[match.group(1)] = True
    return list(paths)


def _load_jinja2(src):
    """Returns the jinja2 module, from Python or else from the Chromium tree,
    or None."""
    try:
        import jinja2
        return jinja2
    except ImportError:
        pass
    third_party = os.path.join(src, 'third_party')
    if not os.path.isfile(os.path.join(third_party, 'jinja2', '__init__.py')):
        return None
    sys.path.append(third_party)
    try:
        import jinja2
        return jinja2
    except ImportError:
        return None


def _xml_errors(src, rel_paths):
    """Parses each existing XML file of rel_paths (relative to src), rendering
    Jinja templates first, with the settings of the build's jinja_template.py
    and undefined variables left empty. Returns (files checked, errors,
    notes)."""
    checked, errors, notes = 0, [], []
    jinja2 = False  # Not loaded yet.
    for rel in rel_paths:
        path = os.path.join(src, rel)
        if not rel.endswith(_XML_SUFFIXES) or not os.path.isfile(path):
            continue
        with open(path, encoding='utf-8') as f:
            text = f.read()
        label = rel
        if '{%' in text:
            if jinja2 is False:
                jinja2 = _load_jinja2(src)
            if jinja2 is None:
                notes.append(f'{rel}: not checked, rendering it needs jinja2')
                continue
            env = jinja2.Environment(undefined=jinja2.ChainableUndefined,
                                     trim_blocks=True,
                                     lstrip_blocks=True,
                                     line_comment_prefix='##')
            try:
                text = env.from_string(text).render()
            except jinja2.TemplateError as e:
                errors.append(f'{rel}: cannot render the template: {e}')
                continue
            label = f'{rel} (as rendered)'
        try:
            xml.parsers.expat.ParserCreate().Parse(text, True)
        except xml.parsers.expat.ExpatError as e:
            lines = text.splitlines()
            context = lines[e.lineno - 1].strip() if e.lineno <= len(lines) else ''
            errors.append(f'{label}:{e.lineno}:{e.offset + 1}: '
                          f'{xml.parsers.expat.ErrorString(e.code)}: '
                          f'{context[:200]}')
            continue
        checked += 1
    return checked, errors, notes


def _defined_resources():
    """Returns {type: set(names)} for resources defined by overlay files."""
    defined = {t: set() for t in ('drawable', 'layout', 'xml', 'dimen', 'id')}
    for path in _overlay_files('.xml'):
        parts = path.split(os.sep)
        # Only Android resources: <...>/res*/<type>[-qualifiers]/<name>.xml
        if len(parts) < 3 or not parts[-3].startswith('res'):
            continue
        res_dir = parts[-2]
        name = os.path.splitext(parts[-1])[0]
        if res_dir.startswith('drawable'):
            defined['drawable'].add(name)
        elif res_dir.startswith('layout'):
            defined['layout'].add(name)
        elif res_dir.startswith('xml'):
            defined['xml'].add(name)
        with open(path, encoding='utf-8') as f:
            content = f.read()
        defined['dimen'].update(re.findall(r'<dimen name="([a-z0-9_]+)"', content))
        defined['id'].update(re.findall(r'<item type="id" name="([a-z0-9_]+)"', content))
        defined['id'].update(re.findall(r'@\+id/([a-z0-9_]+)', content))
    return defined


def _used_resources(src, patch_paths):
    used = set()
    sources = list(_overlay_files('.java', '.xml'))
    for patch_path in patch_paths:
        with open(patch_path, encoding='utf-8') as f:
            added = [l for l in f if l.startswith('+') and not l.startswith('+++')]
        for line in added:
            for res_type_a, res_type_b, name in _RES_REF_RE.findall(line):
                used.add((res_type_a or res_type_b, name))
    for path in sources:
        with open(path, encoding='utf-8') as f:
            for res_type_a, res_type_b, name in _RES_REF_RE.findall(f.read()):
                used.add((res_type_a or res_type_b, name))
    return used


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    src, patch_paths = argv[1], argv[2:]
    errors = []

    for gn_file, ref in _added_gn_paths(patch_paths):
        if not os.path.exists(_resolve(src, gn_file, ref)):
            errors.append(f'{gn_file} references missing file {ref}')

    # Ids declared with @+id in patched layouts count as defined too.
    defined = _defined_resources()
    for patch_path in patch_paths:
        with open(patch_path, encoding='utf-8') as f:
            defined['id'].update(re.findall(r'@\+id/(zinc_[a-z0-9_]+)', f.read()))

    xml_paths = _patched_paths(patch_paths) + sorted(
        os.path.relpath(path, _OVERLAY)
        for path in _overlay_files(*_XML_SUFFIXES))
    xml_checked, xml_errors, notes = _xml_errors(src, dict.fromkeys(xml_paths))
    errors.extend(xml_errors)

    with open(os.path.join(src, _GRD), encoding='utf-8') as f:
        names = re.findall(r'name="IDS_(ZINC_[A-Z0-9_]+)"', f.read())
    strings = {name.lower() for name in names}
    for name, count in sorted(collections.Counter(names).items()):
        if count > 1:
            errors.append(f'{_GRD} defines IDS_{name} {count} times')

    for res_type, name in sorted(_used_resources(src, patch_paths)):
        known = strings if res_type == 'string' else defined[res_type]
        if name not in known:
            errors.append(f'{res_type}/{name} is used but not defined')

    for note in notes:
        print(f'NOTE: {note}', file=sys.stderr)
    for error in errors:
        print(f'ERROR: {error}', file=sys.stderr)
    if errors:
        return 1
    print(f'Checked GN sources, {xml_checked} XML files and '
          f'{len(strings)} Zinc strings: OK')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
