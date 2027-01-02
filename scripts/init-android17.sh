#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$PWD}"
ROOT="$(cd "$ROOT" && pwd -P)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
MANIFEST_SOURCE="$SCRIPT_DIR/../manifests/ghostos-24.0.xml"
LOCAL_MANIFEST_DIR="$ROOT/.repo/local_manifests"
LOCAL_MANIFEST="$LOCAL_MANIFEST_DIR/ghostos-24.0.xml"

command -v repo >/dev/null || { echo "repo is required" >&2; exit 1; }
[[ -f "$MANIFEST_SOURCE" ]] || { echo "Missing pinned LineageOS 24.0 manifest: $MANIFEST_SOURCE" >&2; exit 1; }

# The pinned local manifest is authoritative. Never overwrite a different
# manifest already present in the Android checkout.
mkdir -p "$LOCAL_MANIFEST_DIR"
if [[ -e "$LOCAL_MANIFEST" || -L "$LOCAL_MANIFEST" ]]; then
  [[ -f "$LOCAL_MANIFEST" && ! -L "$LOCAL_MANIFEST" ]] || {
    echo "Refusing non-regular local manifest: $LOCAL_MANIFEST" >&2
    exit 1
  }
  cmp -s "$MANIFEST_SOURCE" "$LOCAL_MANIFEST" || {
    echo "Conflicting local manifest; refusing to overwrite: $LOCAL_MANIFEST" >&2
    exit 1
  }
else
  install -m 0644 "$MANIFEST_SOURCE" "$LOCAL_MANIFEST"
fi

# Use the same LineageOS 24.0 manifest repository and branch as the pinned
# device/vendor projects in manifests/ghostos-24.0.xml.
repo init --partial-clone --no-use-superproject \
  -u https://github.com/LineageOS/android.git \
  -b lineage-24.0 --git-lfs --no-clone-bundle

repo sync -c --no-tags --optimized-fetch --prune -j"${JOBS:-4}"

echo "LineageOS 24.0 source foundation synced with pinned GhostOS larry projects."
echo "Next gate: source build/envsetup.sh; lunch ghostos_larry-userdebug; run the product build."
