# Building Zinc

Zinc is built like Chromium for Android, with Zinc's files and patches applied
first. The scripts in `scripts/` wrap every step.

## Requirements

- Linux x86-64 (Ubuntu 22.04 or newer works best; Chromium does not support
  building Android on macOS or Windows).
- About 100 GB of free disk space for the checkout and one build directory.
- 16 GB of RAM or more (32 GB recommended) and as many CPU cores as you can
  get. A first release build takes several hours on an 8-core machine.
- [depot_tools](https://commondatastorage.googleapis.com/chrome-infra-docs/flat/depot_tools/docs/html/depot_tools_tutorial.html#_setting_up)
  cloned somewhere and added to `PATH`.

By default the Chromium checkout goes next to this repository
(`../chromium`). Set `ZINC_CHROMIUM_DIR` to put it elsewhere:

```sh
export ZINC_CHROMIUM_DIR=/data/chromium
```

## 1. Fetch Chromium

```sh
scripts/fetch_chromium.sh
```

This downloads only the release in `CHROMIUM_VERSION` (no history), syncs its
Android dependencies, installs the build dependencies with
`install-build-deps.sh --android` (pass `--no-install-deps` to skip; it needs
`sudo`), and runs the hooks. Running it again resets `src/` to that release.

## 2. Apply Zinc

```sh
scripts/apply_patches.sh
```

This copies `overlay/` into `src/` as one commit ("Zinc: Add overlay files")
and then applies each patch in `patches/series` as its own commit with
`git am`, so `git log` in `src/` shows exactly what Zinc changes. To start
over from a clean Chromium (for example after pulling new Zinc changes):

```sh
scripts/apply_patches.sh --reset
```

`--reset` discards any uncommitted changes and Zinc commits in `src/`.

## 3. Build

```sh
scripts/build.sh                              # release, arm64 phones
scripts/build.sh args/zinc_release_x64.gn     # release, emulator / x86-64
scripts/build.sh args/zinc_debug_arm64.gn     # developer build
```

The APK is copied to `dist/`. Install it with `adb install -r dist/<apk>`.

| Args file | Use |
| --- | --- |
| `args/zinc_release_arm64.gn` | Phones. Official, optimized build. Package `app.zinc.browser`. |
| `args/zinc_release_x64.gn` | Android emulator, ChromeOS, x86-64 devices. |
| `args/zinc_ci_arm64.gn` | What the *Build APK* GitHub workflow builds: arm64 without link-time optimization. |
| `args/zinc_ci_x64.gn` | The same for x86-64 (*Build APK* with *cpu* `x64`), for the emulator and the *Device test* workflow. |
| `args/zinc_debug_arm64.gn` | Development: component build, DCHECKs, lint and warnings-as-errors on. Package `app.zinc.browser.dev`, so it installs next to a release build. |

Any other target works too, e.g. `scripts/build.sh args/zinc_debug_arm64.gn
chrome_junit_tests` builds the unit tests (run them with
`out/zinc_debug_arm64/bin/run_chrome_junit_tests`).

### Signing

`chrome_public_apk` is signed with Chromium's debug key, which is fine for
testing. To distribute Zinc, sign the APK with your own key so that updates
install over each other:

```sh
apksigner sign --ks zinc-release.jks --out Zinc-signed.apk dist/Zinc-*.apk
```

## Changing Zinc

- **New files** go in `overlay/`, mirroring their path in the Chromium tree,
  and must be listed in the relevant `BUILD.gn` (through a patch).
- **Changes to Chromium files** are patches. Make them in `src/` after
  `scripts/apply_patches.sh`, commit them (amend or `git commit --fixup` the
  matching Zinc commit to keep one logical change per patch), then run:

  ```sh
  scripts/refresh_patches.sh
  ```

  This regenerates `patches/` from the commits after "Zinc: Add overlay
  files" and copies overlay files you edited in `src/` back to `overlay/`.
- **Check your work** without a Chromium checkout:

  ```sh
  gradle -p standalone test        # toolbar model and feature switch unit tests
  scripts/verify_patches.sh        # patches apply, references resolve, XML parses
  ```

  CI runs both on every push.

## Moving to a newer Chromium

1. Put the new version in `CHROMIUM_VERSION` (a tag such as `158.0.8130.40`;
   stable releases are listed at <https://chromiumdash.appspot.com/releases?platform=Android>).
2. `scripts/verify_patches.sh` shows which patches no longer apply.
3. `scripts/fetch_chromium.sh`, then `scripts/apply_patches.sh --reset`.
   When `git am` stops on a patch, fix the conflict, `git am --continue`, and
   finish with `scripts/refresh_patches.sh`.
4. Build, test on a device, and commit the updated `patches/` and
   `CHROMIUM_VERSION`.

## Building on GitHub

The *Build APK* workflow (`.github/workflows/build-apk.yml`) builds the arm64
APK on GitHub's free runners, which public repositories can use without
limits. Start it from the repository's Actions tab: *Build APK*, then *Run
workflow*. When it finishes, the APK is attached to the run as the `zinc-apk`
artifact.

It uses `args/zinc_ci_arm64.gn`: the same app as the release configuration,
without link-time optimization, which saves hours on a 4-core runner.

A free runner has 4 cores and stops each job after 6 hours, while building
Chromium on 4 cores takes the better part of a day. The build therefore runs
in up to 8 chained stages (`build-stage.yml`). Each stage:

1. joins the runner's disks into one ~100 GB volume and adds swap
   (`scripts/ci/prepare_disk.sh`);
2. fetches Chromium and applies Zinc with the regular scripts;
3. sets every source file's timestamp to the same date in the past
   (`scripts/ci/normalize_mtimes.sh`), unpacks the previous stage's build
   output (`restore_out.sh`), and lets Ninja continue for about 5 hours
   (`build_stage.sh`). Because the sources are always older than the
   carried-over output, Ninja only builds what is left;
4. packs its output for the next stage (`save_out.sh`), or uploads the APK.

The first stage compiles the C++ files that Zinc's patches change, and then
the Java code, before anything else, so errors in Zinc's own changes show up in
the first hour or two. Besides the APK, a finished build
uploads `zinc-r8-mapping`, the R8 mapping that turns its obfuscated Java crash
stack traces back into readable names.

Choosing *cpu* `x64` builds an x86-64 APK instead (artifact `zinc-apk-x64`).
The *Device test* workflow installs such an APK on Android emulators with
411dp, 360dp and 320dp wide screens, walks through the first-run screens,
follows a link to an extension's Chrome Web Store page, installs and pins the
extension, switches the extensions menu's *Pin to toolbar* off and on in
several ways, swipes on the address bar of the last tab (which must open a
new tab), and checks that the New Tab page keeps the address bar at the
bottom and that its shortcuts form rows of 4, at most 3
(`scripts/ci/device_smoke_test.sh`). The 320dp screen has hardware keys
instead of a navigation bar, which puts the toolbar in the strip along the
bottom of the screen where gesture navigation's launcher takes sideways
swipes, so the test switches it to 3-button navigation first. It uploads
screenshots, UI dumps and logcat, and prints Java crash stack traces with
readable names.
Start it with the ID of the *Build APK* run (the number at the end of the
run's address). It needs the x64 build: Chromium's arm64 libraries crash at
start-up under the emulator's ARM translation.
