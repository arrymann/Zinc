# Third-party notices

Zinc is a set of patches and new files applied on top of
[Chromium](https://www.chromium.org/), which is distributed under the BSD
license found in Chromium's `LICENSE` file and the licenses of its
`third_party` dependencies. Builds of Zinc include that software.

The toolbar action icons in
`overlay/chrome/browser/ui/android/toolbar/java/res/drawable/zinc_ic_*.xml`
are converted from [Material Symbols](https://github.com/google/material-design-icons)
by Google, licensed under the Apache License, Version 2.0
(<https://www.apache.org/licenses/LICENSE-2.0>). `tools/gen_action_icons.py`
regenerates them. `zinc_ic_new_incognito_tab.xml` reuses the artwork of
Chromium's `ic_incognito_24dp`.

The launcher icon in
`overlay/chrome/android/java/res_base/drawable/zinc_launcher_{foreground,monochrome}.xml`
is the "Chrome" icon of the free Core Gradient set by
[Streamline](https://streamlinehq.com)
(<https://github.com/webalys-hq/streamline-vectors>), licensed under the
Creative Commons Attribution 4.0 International license (CC BY 4.0,
<https://creativecommons.org/licenses/by/4.0/>). It was converted to an Android
vector drawable, scaled and centered on the adaptive icon canvas, and given a
single-color copy for themed icons.

"Chrome", "Chromium" and "Chrome Web Store" are trademarks of Google LLC.
Zinc is not affiliated with or endorsed by Google.
