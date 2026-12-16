#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

(
  cd "$TMP"
  mkdir -p security
  cat > security/Kconfig <<'EOF'
menu "Security options"
config SECURITY
  bool "Security"
endmenu
EOF
  : > security/Makefile
  # shellcheck source=../lib/wildkernels-features.sh
  . "$ROOT/scripts/lib/wildkernels-features.sh"

  register_wildkernels_bbg
  grep -Fqx 'source "security/baseband-guard/Kconfig"' security/Kconfig
  grep -Fqx 'obj-$(CONFIG_BBG) += baseband-guard/' security/Makefile
  python3 - <<'PY'
from pathlib import Path
s = Path("security/Kconfig").read_text()
assert s.count('source "security/baseband-guard/Kconfig"') == 1
assert s.index('source "security/baseband-guard/Kconfig"') < s.rindex("endmenu")
assert r"\n" not in s
PY

  register_wildkernels_bbg
  test "$(grep -Fc 'source "security/baseband-guard/Kconfig"' security/Kconfig)" -eq 1
  test "$(grep -Fc 'obj-$(CONFIG_BBG) += baseband-guard/' security/Makefile)" -eq 1
)

echo "PASS: BBG Kconfig and Makefile registration is valid and idempotent"
