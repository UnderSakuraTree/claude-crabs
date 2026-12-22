#!/bin/bash
# 跑全部测试：hook、安装脚本、App 逻辑，三组互不依赖，同时跑
set -uo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

app() {
  local src=()
  for f in app/Sources/*.swift; do case "$f" in */main.swift) ;; *) src+=("$f") ;; esac; done
  swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -o "$T/test" tests/app/main.swift "${src[@]}" || return 1
  echo '#include <unistd.h>
int main(void) { sleep(60); return 0; }' | cc -x c -o "$T/sleeper" - || return 1
  CRABS_SPRITES="$PWD/app/Resources/clawd" CRABS_BUILTIN_PETS=1 "$T/test" "$T" "$T/sleeper"
}
tests/hook.sh >"$T/hook.log" 2>&1 & h=$!
tests/setup.sh >"$T/setup.log" 2>&1 & s=$!
app >"$T/app.log" 2>&1 & a=$!
rc=0
for x in "hook $h" "setup $s" "app $a"; do
  set -- $x
  if wait "$2"; then r=ok; else r=FAILED; rc=1; fi
  echo "== $1: $r ($(grep -c '^PASS' "$T/$1.log") passed)"
  grep -v '^PASS' "$T/$1.log" || true
done
exit $rc
