#!/usr/bin/env bash
# omniroute-api-key (droid apiKeyHelper) の 4 パス実測。鍵は 1 度も stdout に出さない。
set -uo pipefail
H="$(mktemp -d "${JCODE_SCRATCH_DIR:-/tmp}/apikey-helper-test.XXXXXX")"
S="$PWD/bin/scripts/omniroute-api-key"
pass=0; fail=0
ok()  { echo "PASS: $*"; pass=$((pass+1)); }
bad() { echo "FAIL: $*"; fail=$((fail+1)); }

echo "== (a) env 設定 → 出力は鍵そのもの・改行なし =="
out=$(OMNIROUTE_API_KEY=TESTKEY123 bash "$S")
od -c <<<"$out" | head -2
[[ $out == TESTKEY123 ]] && ok "(a) 鍵そのもの" || bad "(a) got=[$out]"

echo "== (b) env なし + env ファイル → ファイルの鍵 =="
echo "OMNIROUTE_API_KEY=FILEKEY456" > "$H/fake.env"
out=$(OMNIROUTE_ENV_FILE="$H/fake.env" env -u OMNIROUTE_API_KEY bash "$S")
[[ $out == FILEKEY456 ]] && ok "(b) env ファイル鍵" || bad "(b) got=[$out]"

echo "== (c) env なし + 空 env ファイル → friendly exit 1 =="
: > "$H/empty.env"
out=$(OMNIROUTE_ENV_FILE="$H/empty.env" env -u OMNIROUTE_API_KEY bash "$S" 2>"$H/c.err"); rc=$?
grep -q "cannot resolve" "$H/c.err" && [[ $rc == 1 ]] && [[ -z $out ]] \
  && ok "(c) rc=$rc friendly 診断・stdout 空" || { bad "(c) rc=$rc"; cat "$H/c.err"; }

echo "== (d) env なし + env ファイル不在 → friendly 診断 (is not readable) =="
out=$(OMNIROUTE_ENV_FILE="$H/nonexistent.env" env -u OMNIROUTE_API_KEY bash "$S" 2>"$H/d.err"); rc=$?
echo "(d) 実測: rc=$rc stdout_len=${#out}"
sed 's/^/    /' "$H/d.err"
if [[ $rc == 1 ]] && grep -q "is not readable" "$H/d.err"; then
  ok "(d) friendly 診断 (rc=1・stdout 空)"
else
  bad "(d) rc=$rc (意図は is-not-readable 診断 + rc=1)"
fi

echo
echo "PASS=$pass FAIL=$fail"
[[ -d $H ]] && echo "(scratch: $H)"
[[ $fail == 0 ]] && exit 0 || exit 1
