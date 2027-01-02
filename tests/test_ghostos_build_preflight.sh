#!/usr/bin/env bash
# Offline regression for GhostOS Android build RAM/disk preflight.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

cat > "$WORK/bin/repo" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$GHOSTOS_REPO_LOG"
case "$1" in
  init)
    mkdir -p .repo
    : > .repo/manifest.xml
    ;;
  sync)
    exit 23
    ;;
  *)
    echo "unexpected repo command: $*" >&2
    exit 1
    ;;
esac
MOCK
chmod +x "$WORK/bin/repo"
export PATH="$WORK/bin:$PATH"
export GHOSTOS_REPO_LOG="$WORK/repo.log"
: > "$GHOSTOS_REPO_LOG"

# Insufficient RAM must fail before creating the source directory or invoking repo.
RAM_TARGET="$WORK/ram-too-small"
if ANDROID_DIR="$RAM_TARGET" DEVICE=larry GHOSTOS_MIN_RAM_GIB=999999 GHOSTOS_MIN_DISK_GB=1 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/ram.log" 2>&1; then
  echo "Build preflight unexpectedly accepted insufficient RAM" >&2
  exit 1
fi
grep -Fq "requires at least 999999 GiB RAM" "$WORK/ram.log"
test ! -e "$RAM_TARGET"
test ! -s "$GHOSTOS_REPO_LOG"

# Insufficient disk must fail before creating the source directory or invoking repo.
DISK_TARGET="$WORK/disk-too-small"
if ANDROID_DIR="$DISK_TARGET" DEVICE=larry GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=999999 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/disk.log" 2>&1; then
  echo "Build preflight unexpectedly accepted insufficient disk" >&2
  exit 1
fi
grep -Fq "requires at least 999999 GB free disk" "$WORK/disk.log"
test ! -e "$DISK_TARGET"
test ! -s "$GHOSTOS_REPO_LOG"

# Regression: df -Pk reports KiB. 399 GB must not pass a 400 GB threshold.
cat > "$WORK/bin/df" <<'MOCK_DF'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/mock 500000000 100000000 390000000 22%% /\n'
MOCK_DF
chmod +x "$WORK/bin/df"
DISK_399_TARGET="$WORK/disk-399gb"
if ANDROID_DIR="$DISK_399_TARGET" DEVICE=larry GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=400 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/disk-399.log" 2>&1; then
  echo "Build preflight incorrectly accepted 399 GB for a 400 GB minimum" >&2
  exit 1
fi
grep -Fq "requires at least 400 GB free disk" "$WORK/disk-399.log"
test ! -e "$DISK_399_TARGET"
test ! -s "$GHOSTOS_REPO_LOG"
# Exactly 400 decimal GB (390625000 KiB) must be accepted at the threshold.
cat > "$WORK/bin/df" <<'MOCK_DF'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/mock 500000000 100000000 390625000 22%% /\n'
MOCK_DF
chmod +x "$WORK/bin/df"
DISK_400_TARGET="$WORK/disk-400gb"
set +e
ANDROID_DIR="$DISK_400_TARGET" DEVICE=larry JOBS=1 GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=400 \
  bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/disk-400.log" 2>&1
status=$?
set -e
[[ "$status" -eq 23 ]] || {
  echo "Expected 400 GB boundary to reach fake repo sync exit 23, got $status" >&2
  cat "$WORK/disk-400.log" >&2
  exit 1
}
grep -Fq "Host preflight passed:" "$WORK/disk-400.log"
grep -Fq "Initializing LineageOS 24.0 source tree" "$WORK/disk-400.log"
grep -Fq "init " "$GHOSTOS_REPO_LOG"
grep -Fq "sync " "$GHOSTOS_REPO_LOG"
rm "$WORK/bin/df"

# With explicit low test thresholds, preflight passes, preflight passes and repo init/sync is reached.
# The fake sync exits 23 intentionally so no source tree is downloaded.
PASS_TARGET="$WORK/preflight-passed"
set +e
ANDROID_DIR="$PASS_TARGET" DEVICE=larry JOBS=1 GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=1 \
  bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/pass.log" 2>&1
status=$?
set -e
[[ "$status" -eq 23 ]] || {
  echo "Expected fake repo sync exit 23 after preflight, got $status" >&2
  cat "$WORK/pass.log" >&2
  exit 1
}
grep -Fq "Host preflight passed:" "$WORK/pass.log"
grep -Fq "Initializing LineageOS 24.0 source tree" "$WORK/pass.log"
grep -Fq "Syncing GhostOS device foundation" "$WORK/pass.log"
grep -Fq "init " "$GHOSTOS_REPO_LOG"
grep -Fq "sync " "$GHOSTOS_REPO_LOG"

# Android 17 selection must initialize the matching LineageOS branch and install its pinned manifest.
ANDROID17_TARGET="$WORK/android17-source"
: > "$GHOSTOS_REPO_LOG"
set +e
GHOSTOS_ANDROID_VERSION=24.0 ANDROID_DIR="$ANDROID17_TARGET" DEVICE=larry JOBS=1 GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=1 \
  bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/android17.log" 2>&1
status=$?
set -e
[[ "$status" -eq 23 ]] || {
  echo "Expected Android 17 fake repo sync exit 23, got $status" >&2
  cat "$WORK/android17.log" >&2
  exit 1
}
grep -Fq "Initializing LineageOS 24.0 source tree" "$WORK/android17.log"
grep -Fq "init -u https://github.com/LineageOS/android.git -b lineage-24.0 --git-lfs" "$GHOSTOS_REPO_LOG"
test -f "$ANDROID17_TARGET/.repo/local_manifests/ghostos.xml"
grep -Fq 'revision="c61f542b529d561e8b4e1d2dcf33027e437c3740"' "$ANDROID17_TARGET/.repo/local_manifests/ghostos.xml"

# Android 17 manifest contains larry-only device and vendor projects; reject oscaro before repo init.
OSCARO_ANDROID17_TARGET="$WORK/android17-oscaro"
: > "$GHOSTOS_REPO_LOG"
if GHOSTOS_ANDROID_VERSION=24.0 ANDROID_DIR="$OSCARO_ANDROID17_TARGET" DEVICE=oscaro \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/android17-oscaro.log" 2>&1; then
  echo "Android 17 bootstrap unexpectedly accepted unsupported oscaro target" >&2
  exit 1
fi
grep -Fq "LineageOS 24.0 manifest currently supports DEVICE=larry only" "$WORK/android17-oscaro.log"
test ! -e "$OSCARO_ANDROID17_TARGET"
test ! -s "$GHOSTOS_REPO_LOG"

# Reject unsupported source versions before creating a checkout or invoking repo.
INVALID_TARGET="$WORK/android-unsupported"
if GHOSTOS_ANDROID_VERSION=25.0 ANDROID_DIR="$INVALID_TARGET" DEVICE=larry \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/version-invalid.log" 2>&1; then
  echo "Build script unexpectedly accepted unsupported Android version" >&2
  exit 1
fi
grep -Fq "GHOSTOS_ANDROID_VERSION must be 23.2 or 24.0" "$WORK/version-invalid.log"
test ! -e "$INVALID_TARGET"

# Reject invalid or excessive worker counts before creating a checkout or invoking repo.
for invalid_jobs in 0 -1 257 many; do
  JOB_TARGET="$WORK/jobs-$invalid_jobs"
  : > "$GHOSTOS_REPO_LOG"
  if JOBS="$invalid_jobs" ANDROID_DIR="$JOB_TARGET" DEVICE=larry \
      bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/jobs-invalid.log" 2>&1; then
    echo "Build script unexpectedly accepted invalid JOBS=$invalid_jobs" >&2
    exit 1
  fi
  grep -Fq "JOBS must be an integer between 1 and 256" "$WORK/jobs-invalid.log"
  test ! -e "$JOB_TARGET"
  test ! -s "$GHOSTOS_REPO_LOG"
done

# Reject invalid configured minimums before probing the host or invoking repo.
# Zero, negative, non-numeric and oversized values must never reach shell arithmetic.
for invalid_minimum in 0 -1 many 999999999999999999999999999; do
  RAM_TARGET="$WORK/min-ram-$invalid_minimum"
  : > "$GHOSTOS_REPO_LOG"
  if GHOSTOS_MIN_RAM_GIB="$invalid_minimum" ANDROID_DIR="$RAM_TARGET" DEVICE=larry \
      bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/min-ram-invalid.log" 2>&1; then
    echo "Build script unexpectedly accepted GHOSTOS_MIN_RAM_GIB=$invalid_minimum" >&2
    exit 1
  fi
  if [[ "$invalid_minimum" =~ ^[0-9]{7,}$ ]]; then
    grep -Fq "GHOSTOS_MIN_RAM_GIB must not exceed 999999" "$WORK/min-ram-invalid.log"
  else
    grep -Fq "GHOSTOS_MIN_RAM_GIB must be a positive integer" "$WORK/min-ram-invalid.log"
  fi
  test ! -e "$RAM_TARGET"
  test ! -s "$GHOSTOS_REPO_LOG"

  DISK_TARGET="$WORK/min-disk-$invalid_minimum"
  if GHOSTOS_MIN_DISK_GB="$invalid_minimum" ANDROID_DIR="$DISK_TARGET" DEVICE=larry \
      bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/min-disk-invalid.log" 2>&1; then
    echo "Build script unexpectedly accepted GHOSTOS_MIN_DISK_GB=$invalid_minimum" >&2
    exit 1
  fi
  if [[ "$invalid_minimum" =~ ^[0-9]{7,}$ ]]; then
    grep -Fq "GHOSTOS_MIN_DISK_GB must not exceed 999999" "$WORK/min-disk-invalid.log"
  else
    grep -Fq "GHOSTOS_MIN_DISK_GB must be a positive integer" "$WORK/min-disk-invalid.log"
  fi
  test ! -e "$DISK_TARGET"
  test ! -s "$GHOSTOS_REPO_LOG"
done

# A pre-existing conflicting local manifest must be rejected without overwrite.
CONFLICT_TARGET="$WORK/local-manifest-conflict"
mkdir -p "$CONFLICT_TARGET/.repo/local_manifests"
: > "$CONFLICT_TARGET/.repo/manifest.xml"
printf '%s\n' '<manifest><project name="user-owned" /></manifest>' > "$CONFLICT_TARGET/.repo/local_manifests/ghostos.xml"
cp "$CONFLICT_TARGET/.repo/local_manifests/ghostos.xml" "$WORK/local-manifest-before.xml"
: > "$GHOSTOS_REPO_LOG"
if ANDROID_DIR="$CONFLICT_TARGET" DEVICE=larry JOBS=1 GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=1 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/local-manifest-conflict.log" 2>&1; then
  echo "Build script unexpectedly replaced a conflicting local manifest" >&2
  exit 1
fi
grep -Fq "refusing to overwrite a conflicting local manifest" "$WORK/local-manifest-conflict.log"
cmp -s "$WORK/local-manifest-before.xml" "$CONFLICT_TARGET/.repo/local_manifests/ghostos.xml"
test ! -s "$GHOSTOS_REPO_LOG"

echo "GhostOS Linux build-host preflight regression: RAM, disk, minimums and preflight pass paths verified"
