#!/usr/bin/env bash
# Copyright 2026 The Zinc Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Makes room for a Chromium build on a GitHub-hosted Ubuntu runner: removes
# preinstalled toolchains Zinc does not need, then joins the free space of
# the root disk and the temporary disk (/mnt) into one volume mounted at
# MOUNT_POINT, with a swap file for the memory-hungry link and Java steps.
#
# Must run as root. Usage: prepare_disk.sh MOUNT_POINT OWNER

set -euo pipefail

mount_point="${1:?usage: prepare_disk.sh MOUNT_POINT OWNER}"
owner="${2:?usage: prepare_disk.sh MOUNT_POINT OWNER}"
swap_gb=16

echo "Before:"; df -h / /mnt 2>/dev/null || df -h /

rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup \
  /opt/hostedtoolcache/CodeQL /usr/local/share/boost /usr/share/swift \
  /usr/local/share/powershell /opt/az /usr/local/julia* /opt/microsoft \
  /opt/google/chrome /opt/pipx || true
docker image prune --all --force >/dev/null 2>&1 || true

command -v pvcreate >/dev/null || { apt-get update -q && apt-get install -y -q lvm2; }

devices=()
add_backing_file() {
  local dir="$1" reserve_mb="$2"
  local free_mb size_mb
  free_mb=$(df --output=avail -m "${dir}" | tail -1 | tr -d ' ')
  size_mb=$(( free_mb - reserve_mb ))
  (( size_mb > 1024 )) || return 0
  fallocate -l "${size_mb}M" "${dir}/zinc-build-pv.img"
  devices+=("$(losetup --find --show "${dir}/zinc-build-pv.img")")
}
add_backing_file / 4096
if mountpoint -q /mnt; then add_backing_file /mnt 1024; fi
(( ${#devices[@]} > 0 )) || { echo "No free disk space found" >&2; exit 1; }

pvcreate -q "${devices[@]}"
vgcreate -q zincvg "${devices[@]}"
lvcreate -q -l 100%FREE -n build zincvg
mkfs.ext4 -q -m 0 -E lazy_itable_init=1,lazy_journal_init=1 /dev/zincvg/build
mkdir -p "${mount_point}"
mount -o noatime /dev/zincvg/build "${mount_point}"
chown "${owner}" "${mount_point}"

fallocate -l "${swap_gb}G" "${mount_point}/swapfile"
chmod 600 "${mount_point}/swapfile"
mkswap -q "${mount_point}/swapfile"
swapon "${mount_point}/swapfile"

echo "After:"; df -h "${mount_point}"; free -g
