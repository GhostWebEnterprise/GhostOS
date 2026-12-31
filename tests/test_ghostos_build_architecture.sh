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

cat > "$WORK/bin/repo" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GHOSTOS_REPO_LOG"
exit 99
MOCK
chmod +x "$WORK/bin/repo"
: > "$WORK/repo.log"

TARGET="$WORK/unsupported-host"
if PATH="$WORK/bin:$PATH" GHOSTOS_REPO_LOG="$WORK/repo.log" ANDROID_DIR="$TARGET" \
    DEVICE=larry GHOSTOS_MIN_RAM_GIB=1 GHOSTOS_MIN_DISK_GB=1 \
    bash "$ROOT/scripts/ghostos-build.sh" > "$WORK/output.log" 2>&1; then
  echo "Build script unexpectedly accepted Linux/aarch64" >&2
  exit 1
fi

grep -Fq 'require Linux x86_64; detected Linux/aarch64' "$WORK/output.log"
test ! -e "$TARGET"
test ! -s "$WORK/repo.log"
echo "GhostOS host architecture preflight regression: PASS"
