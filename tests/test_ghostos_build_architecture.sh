#!/usr/bin/env bash
# Regression: unsupported host OS/architecture must fail before checkout or repo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

cat > "$WORK/bin/uname" <<'MOCK'
#!/usr/bin/env bash
case "${1:-}" in
  -s) printf 'Linux\n' ;;
  -m) printf 'aarch64\n' ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$WORK/bin/uname"

# Deliberately omit the repo launcher: unsupported hosts must fail on the
# platform preflight, not misleadingly report a missing Android dependency.
ln -s "$(command -v dirname)" "$WORK/bin/dirname"
ln -s "$(command -v nproc)" "$WORK/bin/nproc"

TARGET="$WORK/unsupported-host"
if PATH="$WORK/bin" ANDROID_DIR="$TARGET" \
    DEVICE=larry GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=1 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/output.log" 2>&1; then
  echo "Build script unexpectedly accepted Linux/aarch64" >&2
  exit 1
fi

grep -Fq 'require Linux x86_64; detected Linux/aarch64' "$WORK/output.log"
test ! -e "$TARGET"
echo "GhostOS host architecture preflight regression: PASS"
