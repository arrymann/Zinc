#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Runs one time-boxed stage of the CI build. The first stage generates the
# build directory and compiles the Java code first, so mistakes in Zinc's
# Java surface within the first hours rather than at the end. Every stage
# then builds the APK until DEADLINE (seconds since the epoch) and stops
# cleanly, so the next stage can continue from the saved output.
#
# Prints done=true or done=false to $GITHUB_OUTPUT when set. Exits non-zero
# only if the build itself fails.
#
# Usage: build_stage.sh STAGE ARGS_FILE DEADLINE

set -euo pipefail
source "$(dirname "$0")/../common.sh"

stage="${1:?usage: build_stage.sh STAGE ARGS_FILE DEADLINE}"
args_file="${2:?usage: build_stage.sh STAGE ARGS_FILE DEADLINE}"
deadline="${3:?usage: build_stage.sh STAGE ARGS_FILE DEADLINE}"

out_dir="out/$(basename "${args_file}" .gn)"
cd "${ZINC_SRC_DIR}"

if [[ ! -f "${out_dir}/build.ninja" ]]; then
  [[ "${stage}" == 1 ]] || die "Stage ${stage} has no build directory to continue from."
  mkdir -p "${out_dir}"
  cp "${args_file}" "${out_dir}/args.gn"
  gn gen "${out_dir}"
fi

report() {
  echo "done=$1" | tee -a "${GITHUB_OUTPUT:-/dev/null}"
}

# Builds TARGETS until the deadline. Returns 0 when finished, 124 when out of
# time, and the build's own status when it fails.
build_until_deadline() {
  local remaining=$(( deadline - $(date +%s) ))
  if (( remaining < ${ZINC_MIN_BUILD_SECONDS:-300} )); then
    log "Too little time left in this stage; stopping."
    return 124
  fi
  log "Building $* for at most $(( remaining / 60 )) minutes"
  local status=0
  timeout --signal=INT --kill-after=300 "${remaining}" \
    autoninja -C "${out_dir}" "$@" || status=$?
  return "${status}"
}

# Builds TARGETS (one Ninja run). Exits the stage when it runs out of time or
# the build fails.
build_step() {
  local status=0
  build_until_deadline "$@" || status=$?
  if (( status == 124 )); then
    log "Out of time; the next stage continues the build."
    report false
    exit 0
  elif (( status != 0 )); then
    die "Building $* failed (exit status ${status})."
  fi
}

if [[ "${stage}" == 1 ]]; then
  # Compile the C++ files that Zinc's patches change, then the Java code,
  # before everything else, so that mistakes in Zinc's own changes fail the
  # build within its first hour. "file.cc^" names the object file built from
  # file.cc; files that this configuration does not compile are skipped.
  zinc_objects=()
  while IFS= read -r source; do
    if ninja -C "${out_dir}" -t query "../../${source}" > /dev/null 2>&1; then
      zinc_objects+=("../../${source}^")
    fi
  done < <(zinc_patches | xargs grep -h '^+++ b/' | sed 's#^+++ b/##' |
             grep -E '\.(cc|cpp|mm)$' | sort -u)
  if (( ${#zinc_objects[@]} > 0 )); then
    build_step "${zinc_objects[@]}"
  fi
  build_step chrome/android:chrome_java
fi
build_step chrome_public_apk

log "Build finished: ${out_dir}/apks/ChromePublic.apk"
report true
