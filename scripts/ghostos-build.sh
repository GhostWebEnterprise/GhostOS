#!/usr/bin/env bash
set -euo pipefail

DEVICE="${DEVICE:-larry}"
JOBS="${JOBS:-$(nproc)}"
GHOSTOS_ANDROID_VERSION="${GHOSTOS_ANDROID_VERSION:-24.0}"
case "$GHOSTOS_ANDROID_VERSION" in
  23.2|24.0) ;;
  *) echo "ERROR: GHOSTOS_ANDROID_VERSION must be 23.2 or 24.0" >&2; exit 1 ;;
esac
# Validate the worker count before any checkout directory or repo operation.
# This prevents accidental -j0 and unreasonable values from reaching repo/Soong.
if [[ ! "$JOBS" =~ ^[1-9][0-9]{0,2}$ ]] || (( JOBS > 256 )); then
  echo "ERROR: JOBS must be an integer between 1 and 256" >&2
  exit 1
fi
if [[ "$GHOSTOS_ANDROID_VERSION" == "24.0" && "$DEVICE" != "larry" ]]; then
  echo "ERROR: LineageOS 24.0 manifest currently supports DEVICE=larry only" >&2
  exit 1
fi
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
ANDROID_DIR="${ANDROID_DIR:-${GHOSTOS_ANDROID_DIR:-$ROOT/../ghostos-android${GHOSTOS_ANDROID_VERSION}-larry}}"
MANIFEST="$ROOT/manifests/ghostos-${GHOSTOS_ANDROID_VERSION}.xml"
LINEAGE_BRANCH="lineage-${GHOSTOS_ANDROID_VERSION}"

usage() {
  echo "Usage: GHOSTOS_ANDROID_VERSION=23.2|24.0 DEVICE=larry|oscaro JOBS=<n> $0"
  echo
  echo "This bootstrap uses LineageOS ${GHOSTOS_ANDROID_VERSION}."
  echo "23.2 selects Android 16; 24.0 selects Android 17 / API 37."
  echo "No full product build, flashable image or physical-device boot is verified by this script."
}

[[ -f "$MANIFEST" ]] || { echo "ERROR: missing $MANIFEST" >&2; exit 1; }

# AOSP/LineageOS product builds require the supported Linux x86_64 host.
# Reject unsupported hosts before creating a checkout or invoking repo.
HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"
if [[ "$HOST_OS" != "Linux" || "$HOST_ARCH" != "x86_64" ]]; then
  echo "ERROR: GhostOS Android product builds require Linux x86_64; detected ${HOST_OS:-unknown}/${HOST_ARCH:-unknown}" >&2
  exit 1
fi

# Check repo only after the host check so unsupported systems receive the
# actionable platform error even when the Android repo launcher is unavailable.
command -v repo >/dev/null || { echo "ERROR: repo is required on a supported Linux x86_64 host" >&2; exit 1; }

# Resolve existing symlinks and missing path components before creating the target.
# This lets the safety checks reject an in-repository path without leaving a
# directory behind in the GhostOS checkout.
ANDROID_DIR="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$ANDROID_DIR")"

if [[ "$ANDROID_DIR" == "/" ]]; then
  echo "ERROR: Android source directory must not be the filesystem root: $ANDROID_DIR" >&2
  exit 1
fi

# Never initialize or sync a full Android source tree inside or above GhostOS.
case "$ANDROID_DIR/" in
  "$ROOT/"*)
    echo "ERROR: Android source directory must be outside the GhostOS repository: $ANDROID_DIR" >&2
    exit 1
    ;;
esac
case "$ROOT/" in
  "$ANDROID_DIR/"*)
    echo "ERROR: Android source directory must not contain the GhostOS repository: $ANDROID_DIR" >&2
    exit 1
    ;;
esac

# Do not start a full LineageOS sync on a host that cannot complete a product build.
# The defaults match a 64-GB-class Linux builder with at least 400 GB free disk.
MIN_RAM_GIB="${GHOSTOS_MIN_RAM_GIB:-56}"
MIN_DISK_GB="${GHOSTOS_MIN_DISK_GB:-400}"
[[ "$MIN_RAM_GIB" =~ ^[1-9][0-9]*$ ]] || {
  echo "ERROR: GHOSTOS_MIN_RAM_GIB must be a positive integer" >&2
  exit 1
}
# Bound decimal input before Bash arithmetic: oversized values can overflow
# signed integers and turn a fail-closed capacity threshold into a negative one.
if (( ${#MIN_RAM_GIB} > 6 )); then
  echo "ERROR: GHOSTOS_MIN_RAM_GIB must not exceed 999999" >&2
  exit 1
fi
[[ "$MIN_DISK_GB" =~ ^[1-9][0-9]*$ ]] || {
  echo "ERROR: GHOSTOS_MIN_DISK_GB must be a positive integer" >&2
  exit 1
}
if (( ${#MIN_DISK_GB} > 6 )); then
  echo "ERROR: GHOSTOS_MIN_DISK_GB must not exceed 999999" >&2
  exit 1
fi
[[ -r /proc/meminfo ]] || {
  echo "ERROR: Linux /proc/meminfo is required; run the Android build on a Linux host" >&2
  exit 1
}
MEM_TOTAL_KIB="$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)"
[[ "$MEM_TOTAL_KIB" =~ ^[1-9][0-9]*$ ]] || {
  echo "ERROR: could not determine total Linux memory from /proc/meminfo" >&2
  exit 1
}
MIN_RAM_KIB=$((MIN_RAM_GIB * 1024 * 1024))
if (( MEM_TOTAL_KIB < MIN_RAM_KIB )); then
  echo "ERROR: GhostOS full build requires at least ${MIN_RAM_GIB} GiB RAM; detected $((MEM_TOTAL_KIB / 1024 / 1024)) GiB" >&2
  exit 1
fi

DISK_PROBE="$ANDROID_DIR"
while [[ ! -d "$DISK_PROBE" ]]; do
  PARENT_DIR="$(dirname "$DISK_PROBE")"
  [[ "$PARENT_DIR" != "$DISK_PROBE" ]] || {
    echo "ERROR: could not locate an existing filesystem for $ANDROID_DIR" >&2
    exit 1
  }
  DISK_PROBE="$PARENT_DIR"
done
DISK_AVAILABLE_KIB="$(df -Pk "$DISK_PROBE" | awk 'END { print $4 }')"
[[ "$DISK_AVAILABLE_KIB" =~ ^[0-9]+$ ]] || {
  echo "ERROR: could not determine free disk space for $DISK_PROBE" >&2
  exit 1
}
# df -Pk reports KiB; convert decimal GB to KiB (1 GB = 1,000,000,000 bytes).
MIN_DISK_KIB=$((MIN_DISK_GB * 1000000000 / 1024))
if (( DISK_AVAILABLE_KIB < MIN_DISK_KIB )); then
  echo "ERROR: GhostOS full build requires at least ${MIN_DISK_GB} GB free disk; detected $((DISK_AVAILABLE_KIB * 1024 / 1000000000)) GB" >&2
  exit 1
fi
echo "==> Host preflight passed: $((MEM_TOTAL_KIB / 1024 / 1024)) GiB RAM and $((DISK_AVAILABLE_KIB * 1024 / 1000000000)) GB free disk"

mkdir -p "$ANDROID_DIR"
ANDROID_DIR="$(cd "$ANDROID_DIR" && pwd -P)"
cd "$ANDROID_DIR"

# A fresh checkout has no .repo/manifest.xml. Initialize it before creating
# local_manifests; otherwise a new checkout incorrectly skips repo init.
if [[ ! -f ".repo/manifest.xml" ]]; then
  echo "==> Initializing LineageOS ${GHOSTOS_ANDROID_VERSION} source tree"
  repo init -u https://github.com/LineageOS/android.git -b "$LINEAGE_BRANCH" --git-lfs
fi

# Preserve any pre-existing local manifest. A stale or user-owned file at
# this path must be reviewed explicitly rather than silently replaced.
LOCAL_MANIFEST=".repo/local_manifests/ghostos.xml"
if [[ -e "$LOCAL_MANIFEST" || -L "$LOCAL_MANIFEST" ]]; then
  if [[ ! -f "$LOCAL_MANIFEST" || -L "$LOCAL_MANIFEST" ]] || ! cmp -s "$MANIFEST" "$LOCAL_MANIFEST"; then
    echo "ERROR: refusing to overwrite a conflicting local manifest: $ANDROID_DIR/$LOCAL_MANIFEST" >&2
    exit 1
  fi
else
  mkdir -p ".repo/local_manifests"
  install -m 0644 "$MANIFEST" "$LOCAL_MANIFEST"
fi
echo "==> Syncing GhostOS device foundation"
repo sync -c --no-clone-bundle --no-tags -j"$JOBS"

# Overlay GhostOS-owned apps only after the upstream device tree is synced.
if [[ "$DEVICE" == "larry" ]]; then
  DEVICE="$DEVICE" ANDROID_DIR="$ANDROID_DIR" bash "$ROOT/scripts/integrate-ghostos-apps.sh" "$ANDROID_DIR"
else
  echo "==> Skipping larry-only GhostOS app overlay for $DEVICE"
fi

echo "==> Selecting GhostOS product"
source build/envsetup.sh
if [[ "$DEVICE" == "larry" ]]; then
  lunch ghostos_larry-userdebug
else
  echo "ERROR: no dedicated GhostOS product target is defined for $DEVICE" >&2
  exit 1
fi

echo "==> Building $DEVICE"
# Build the selected GhostOS product; do not fall back to lineage_larry.
m bacon

echo "==> Build completed for $DEVICE"
