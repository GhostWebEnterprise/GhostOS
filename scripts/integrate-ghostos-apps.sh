#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANDROID_DIR="${1:-${ANDROID_DIR:-$ROOT/android}}"
DEVICE="${DEVICE:-larry}"

if [[ "$DEVICE" != "larry" ]]; then
  echo "ERROR: GhostOS app integration is currently defined only for larry (got: $DEVICE)" >&2
  exit 2
fi

DEVICE_PATH="$ANDROID_DIR/device/oneplus/larry"
DEVICE_MK="$DEVICE_PATH/device.mk"
PRODUCTS_MK="$DEVICE_PATH/AndroidProducts.mk"
GHOSTOS_PRODUCT="$DEVICE_PATH/ghostos_larry.mk"
[[ -f "$DEVICE_MK" ]] || { echo "ERROR: missing larry device makefile: $DEVICE_MK" >&2; exit 1; }
[[ -f "$PRODUCTS_MK" ]] || { echo "ERROR: missing larry AndroidProducts.mk: $PRODUCTS_MK" >&2; exit 1; }
[[ -f "$DEVICE_PATH/lineage_larry.mk" ]] || { echo "ERROR: missing upstream lineage_larry.mk product" >&2; exit 1; }
[[ -f "$ROOT/packages/apps/GhostOSSecurityCenter/Android.bp" ]] || { echo "ERROR: Security Center Soong module is missing" >&2; exit 1; }
[[ -f "$ROOT/packages/apps/GhostOSAuditor/Android.bp" ]] || { echo "ERROR: GhostOS Auditor Soong module is missing" >&2; exit 1; }
[[ -f "$ROOT/packages/apps/GhostOSPrivacyCenter/Android.bp" ]] || { echo "ERROR: GhostOS Privacy Center Soong module is missing" >&2; exit 1; }
[[ -f "$ROOT/vendor/ghostos/config.mk" ]] || { echo "ERROR: GhostOS product config is missing" >&2; exit 1; }

# Preflight every overlay file before changing the Android source tree.
# Re-running is safe when an existing file is byte-identical; conflicting
# upstream/local content is never silently overwritten by cp.
check_overlay_conflicts() {
  local source_dir="$1"
  local destination_dir="$2"
  local source_file relative_path destination_file
  while IFS= read -r -d '' source_file; do
    relative_path="${source_file#"$source_dir"/}"
    destination_file="$destination_dir/$relative_path"
    if [[ -e "$destination_file" || -L "$destination_file" ]]; then
      if [[ ! -f "$destination_file" ]] || ! cmp -s "$source_file" "$destination_file"; then
        echo "ERROR: refusing to overwrite conflicting Android source file: $destination_file" >&2
        return 1
      fi
    fi
  done < <(find "$source_dir" -type f -print0)
}
check_overlay_conflicts "$ROOT/packages/apps/GhostOSSecurityCenter" "$ANDROID_DIR/packages/apps/GhostOSSecurityCenter"
check_overlay_conflicts "$ROOT/packages/apps/GhostOSAuditor" "$ANDROID_DIR/packages/apps/GhostOSAuditor"
check_overlay_conflicts "$ROOT/packages/apps/GhostOSPrivacyCenter" "$ANDROID_DIR/packages/apps/GhostOSPrivacyCenter"
if [[ -e "$ANDROID_DIR/vendor/ghostos/config.mk" || -L "$ANDROID_DIR/vendor/ghostos/config.mk" ]]; then
  if [[ ! -f "$ANDROID_DIR/vendor/ghostos/config.mk" ]] || ! cmp -s "$ROOT/vendor/ghostos/config.mk" "$ANDROID_DIR/vendor/ghostos/config.mk"; then
    echo "ERROR: refusing to overwrite conflicting Android source file: $ANDROID_DIR/vendor/ghostos/config.mk" >&2
    exit 1
  fi
fi

# Validate the product target and temporary path before the first source-tree
# mutation. A conflicting product must not leave copied apps or edited makefiles
# behind, and a pre-existing temp path (especially a symlink) must never be
# followed by the redirection below.
PRODUCT_TMP="$GHOSTOS_PRODUCT.ghostos-tmp"
EXPECTED_PRODUCT="$(mktemp)"
trap 'rm -f "$EXPECTED_PRODUCT"' EXIT
cat > "$EXPECTED_PRODUCT" <<'EOF'
# GhostOS product identity layered on the pinned LineageOS larry product.
$(call inherit-product, device/oneplus/larry/lineage_larry.mk)

PRODUCT_NAME := ghostos_larry
PRODUCT_DEVICE := larry
EOF
if [[ -e "$GHOSTOS_PRODUCT" || -L "$GHOSTOS_PRODUCT" ]]; then
  if [[ ! -f "$GHOSTOS_PRODUCT" || -L "$GHOSTOS_PRODUCT" ]] || ! cmp -s "$EXPECTED_PRODUCT" "$GHOSTOS_PRODUCT"; then
    echo "ERROR: refusing to overwrite an existing non-GhostOS product file: $GHOSTOS_PRODUCT" >&2
    exit 1
  fi
fi
if [[ -e "$PRODUCT_TMP" || -L "$PRODUCT_TMP" ]]; then
  echo "ERROR: refusing to use an existing GhostOS product temporary path: $PRODUCT_TMP" >&2
  exit 1
fi

mkdir -p "$ANDROID_DIR/packages/apps/GhostOSSecurityCenter" "$ANDROID_DIR/packages/apps/GhostOSAuditor" "$ANDROID_DIR/packages/apps/GhostOSPrivacyCenter" "$ANDROID_DIR/vendor/ghostos"
cp -a "$ROOT/packages/apps/GhostOSSecurityCenter/." "$ANDROID_DIR/packages/apps/GhostOSSecurityCenter/"
cp -a "$ROOT/packages/apps/GhostOSAuditor/." "$ANDROID_DIR/packages/apps/GhostOSAuditor/"
cp -a "$ROOT/packages/apps/GhostOSPrivacyCenter/." "$ANDROID_DIR/packages/apps/GhostOSPrivacyCenter/"
cp "$ROOT/vendor/ghostos/config.mk" "$ANDROID_DIR/vendor/ghostos/config.mk"

if ! grep -Fq 'inherit-product, vendor/ghostos/config.mk' "$DEVICE_MK"; then
  cat >> "$DEVICE_MK" <<'EOF'

# GhostOS first-party system applications.
$(call inherit-product, vendor/ghostos/config.mk)
EOF
fi

# Register a distinct lunch target instead of silently building lineage_larry.
# The GhostOS product inherits the exact pinned upstream device product and
# changes only the product identity; device/vendor configuration stays upstream.
cat > "$PRODUCT_TMP" <<'EOF'
# GhostOS product identity layered on the pinned LineageOS larry product.
$(call inherit-product, device/oneplus/larry/lineage_larry.mk)

PRODUCT_NAME := ghostos_larry
PRODUCT_DEVICE := larry
EOF
mv "$PRODUCT_TMP" "$GHOSTOS_PRODUCT"

if ! grep -Fq '$(LOCAL_DIR)/ghostos_larry.mk' "$PRODUCTS_MK"; then
  cat >> "$PRODUCTS_MK" <<'EOF'

# GhostOS larry product target.
PRODUCT_MAKEFILES += \
    $(LOCAL_DIR)/ghostos_larry.mk
EOF
fi

grep -Fq 'inherit-product, vendor/ghostos/config.mk' "$DEVICE_MK"
grep -Fq 'GhostOSSecurityCenter' "$ANDROID_DIR/vendor/ghostos/config.mk"
grep -Fq 'GhostOSAuditor' "$ANDROID_DIR/vendor/ghostos/config.mk"
grep -Fq 'GhostOSPrivacyCenter' "$ANDROID_DIR/vendor/ghostos/config.mk"
grep -Fq 'PRODUCT_NAME := ghostos_larry' "$GHOSTOS_PRODUCT"
grep -Fq '$(LOCAL_DIR)/ghostos_larry.mk' "$PRODUCTS_MK"
echo "GhostOS apps and ghostos_larry lunch target integrated into the larry product configuration."
