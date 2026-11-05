#!/usr/bin/env bash
# omniroute-combos の end-to-end 検証 (隔離 sandbox) — SKILL.md の
# "Write side" 表を再測定するためのハーネス。
#
# skill (verify-omniroute-combos) の隔離レシピに従い、HOME / XDG_CONFIG_HOME /
# XDG_CACHE_HOME / DSH_HOME / VIX_HOME / FACTORY_HOME / OMNIROUTE_URL を
# すべて sandbox へ向ける。
# 書き込みは sandbox と $JCODE_SCRATCH_DIR (既定 /tmp) 配下だけ。偽サーバが
# 127.0.0.1:20997 を bind する。実ファイル (~/.vix/providers.json など 6 本) は
# 前後ハッシュ比較で 1 バイトも変わらないことを証明する。
#
# 必要: bash / node / curl / jq。リポジトリルートはスクリプト位置から解決する
# ので、どこから実行してもよい。PASS/FAIL を stdout へ出し、FAIL あれば exit 1。
set -uo pipefail
# fixture の作成 (cat >) は umask に依存する。vix や systemd の一部シェルは
# 0077 で動くので、fixture が 600 になり generator の chmod --reference がその
# まま維持してしまい S1 の 0644 検証が環境の差で落ちる。基準は 022 で固定。
umask 022

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$here/../../.." && pwd)
product="$repo_root/bin/scripts/omniroute-combos/omniroute-combos"
while (($#)); do
  case $1 in
    --product) product=${2:?--product needs a path}; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "e2e.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ -r $product ]] || { echo "e2e.sh: cannot read $product" >&2; exit 2; }

SCRATCH="${JCODE_SCRATCH_DIR:-/tmp}/vix-combos-e2e"
rm -rf "$SCRATCH"
mkdir -p "$SCRATCH"
V="$SCRATCH/sandbox"
GEN="$SCRATCH/gen"
cp "$product" "$GEN"

fail=0
ok()   { echo "PASS: $*"; }
bad()  { echo "FAIL: $*"; fail=1; }

# --- 実ファイルの漏れ検知用ハッシュ ------------------------------------------
REAL_VIX="$HOME/.vix/providers.json"
REAL_CACHE="$HOME/.cache/omniroute/combos.json"
REAL_DSH="$HOME/.dsh/omniroute-combos.json"
REAL_OC="$HOME/.config/opencode/omniroute-combos.json"
REAL_JCODE="$HOME/.jcode/config.toml"
REAL_FACTORY="$HOME/.factory/settings.json"
hash_real() {
  local f
  for f in "$REAL_VIX" "$REAL_CACHE" "$REAL_DSH" "$REAL_OC" "$REAL_JCODE" "$REAL_FACTORY"; do
    [[ -f $f ]] && sha256sum "$f" || echo "absent $f"
  done
}
hash_real >"$SCRATCH/real.before"

# --- sandbox の土台 -----------------------------------------------------------
mkhome() {
  rm -rf "$V"
  mkdir -p "$V/home/.vix" "$V/home/.dsh" "$V/home/.config/opencode" \
           "$V/home/.cache/omniroute" "$V/home/.jcode" "$V/home/.factory"
  # droid の fixture。テーマ等の settings.json 固有キーと「ユーザの」カスタム
  # モデル (localhost:1234 = 手動エントリ)、そして 20997 (偽サーバ) を向いた
  # 生成済み stale エントリを持つ。stale エントリは S1 で生成物に置き換わり、
  # ユーザエントリは以降の全シナリオで温存される。
  cat >"$V/home/.factory/settings.json" <<'EOF'
{
  "theme": "dark",
  "customModels": [
    {
      "model": "local/nunchaku",
      "displayName": "Local LLM",
      "baseUrl": "http://127.0.0.1:1234/v1",
      "apiKey": "sk-local"
    },
    {
      "model": "auto/best-coding",
      "displayName": "stale omniroute entry",
      "baseUrl": "http://127.0.0.1:20997/v1",
      "apiKey": "stale"
    }
  ]
}
EOF
  cp "$V/home/.factory/settings.json" "$SCRATCH/factory.original.json"

  cat >"$V/home/.jcode/config.toml" <<'EOF'
# jcode の設定 (fixture)
model = "omniroute/static-thrifty"

[providers.omniroute]
api_base = "http://127.0.0.1:20128/v1"

[[providers.omniroute.models]]
id = "auto/best-coding"
context_window = 1050000

[other]
x = 1
EOF
  cat >"$V/home/.vix/providers.json" <<'EOF'
{
  "schema_version": 1,
  "providers": [
    {
      "id": "omniroute",
      "display_name": "OmniRoute",
      "model_prefix": "omniroute",
      "wire_format": "chat_completions",
      "inference": {
        "base_url": "http://127.0.0.1:20128/v1",
        "auth_scheme": "bearer"
      },
      "credential_methods": [
        {
          "kind": "api_key",
          "env_var": "OMNIROUTE_API_KEY",
          "keyring": "omniroute-api-key"
        }
      ],
      "models": [
        {
          "spec": "omniroute/auto/best-coding",
          "display_name": "best-coding",
          "context_window": 200000
        },
        {
          "spec": "omniroute/auto/chat",
          "display_name": "chat",
          "context_window": 200000
        }
      ],
      "local": true
    },
    {
      "id": "other-provider",
      "display_name": "Other",
      "models": [
        { "spec": "other/foo", "display_name": "foo", "context_window": 8192 }
      ]
    }
  ],
  "auth_logins": [],
  "notes": "top-level extra key"
}
EOF
  cp "$V/home/.vix/providers.json" "$SCRATCH/providers.original.json"
}

SB_CACHE="$V/home/.cache/omniroute/combos.json"
SB_DSH="$V/home/.dsh/omniroute-combos.json"
SB_OC="$V/home/.config/opencode/omniroute-combos.json"
SB_JCODE="$V/home/.jcode/config.toml"
SB_VIX="$V/home/.vix/providers.json"
SB_FACTORY="$V/home/.factory/settings.json"

# --- 偽 OmniRoute サーバ (node) ------------------------------------------------
PORT=20997
MODELS="$SCRATCH/models.json"
cat >"$MODELS" <<'EOF'
{"data": [
  {"id": "auto/best-coding", "owned_by": "combo", "context_length": 1050000},
  {"id": "auto/chat", "owned_by": "combo", "context_length": 1050000},
  {"id": "auto/coding:cheap", "owned_by": "combo", "context_length": 400000},
  {"id": "auto/noctx", "owned_by": "combo"},
  {"id": "static-thrifty", "owned_by": "combo", "context_length": 1000000,
   "max_output_tokens": 65536},
  {"id": "vendor/x", "owned_by": "openai", "context_length": 128000}
]}
EOF
cat >"$SCRATCH/server.js" <<'EOF'
const http = require("http");
const fs = require("fs");
const port = parseInt(process.argv[2], 10);
const modelsFile = process.argv[3];
http.createServer((req, res) => {
  if (req.url === "/v1/models") {
    const body = fs.readFileSync(modelsFile);
    res.writeHead(200, {"Content-Type": "application/json", "Content-Length": body.length});
    res.end(body);
  } else {
    res.writeHead(404, {"Content-Length": 0});
    res.end();
  }
}).listen(port, "127.0.0.1");
EOF
node "$SCRATCH/server.js" "$PORT" "$MODELS" &
SERVER=$!
trap 'kill $SERVER 2>/dev/null; wait $SERVER 2>/dev/null' EXIT
# 二重起動の検知: 前回の暴走 server が残っていると新しい server は
# EADDRINUSE で即死し、以降の curl は「古い server」に流れる。古い server は
# rm -rf 済みの models.json を指すため結果が developer の想定とズレ、S1 から
# 壊れる。port 先取りで指示を出し、死んだら即異常終了させる。
sleep 0.3
if ! kill -0 $SERVER 2>/dev/null; then
  echo "FAIL: fake server did not start (port $PORT busy? A stale server from a previous run is likely still listening)" >&2
  exit 2
fi
server_up=0
for _ in $(seq 1 50); do
  if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/v1/models" -o /dev/null 2>/dev/null; then
    server_up=1; break
  fi
  sleep 0.1
done
if [[ $server_up != 1 ]]; then
  echo "FAIL: fake server did not start (node?)"
  exit 2
fi

run_gen() { # 引数: --check 等
  run_gen_at "http://127.0.0.1:$PORT" "$@"
}
run_gen_at() { # $1 = OMNIROUTE_URL の値、残りは generator への引数
  env -i \
    HOME="$V/home" \
    XDG_CONFIG_HOME="$V/home/.config" \
    XDG_CACHE_HOME="$V/home/.cache" \
    DSH_HOME="$V/home/.dsh" \
    VIX_HOME="$V/home/.vix" \
    FACTORY_HOME="$V/home/.factory" \
    OMNIROUTE_URL="$1" \
    OMNIROUTE_ENV_FILE=/nonexistent \
    PATH="/home/coma/.nix-profile/bin:/run/current-system/sw/bin:/usr/bin:/bin" \
    bash "$GEN" "${@:2}"
}

vix_models_specs() {
  jq -r '[.providers[] | select(.id == "omniroute")][0].models
         | sort_by(.spec) | map(.spec) | join(",")' "$SB_VIX"
}
vix_model_field() { # $1 = spec, $2 = jq path
  jq -r --arg s "$1" '[.providers[] | select(.id == "omniroute")][0].models
         | map(select(.spec == $s))[0] | '"$2" "$SB_VIX"
}
outside_models() { # $1 = file
  jq -S 'del(.providers[] | select(type == "object" and .id == "omniroute") | .models)' "$1"
}
hash_sb() {
  sha256sum "$SB_CACHE" "$SB_DSH" "$SB_OC" "$SB_JCODE" "$SB_VIX" "$SB_FACTORY" 2>/dev/null \
    | awk '{print $1, $2}'
}

# omniroute エントリの抽出 (/after 正規化)。$1 = file, $2 = baseUrl
factory_entries_at() {
  jq -S --arg b "$2" '[.customModels[]? | select(type == "object" and .baseUrl == $b)]' "$1"
}
factory_user_entries() {
  jq -S --arg b "$2" '[(.customModels[]? | select((type == "object" and .baseUrl == $b) | not))] | if length == 0 then empty else . end' "$1"
}

echo "=== S1: 初回 apply (5 combo) ==="
mkhome
run_gen >"$SCRATCH/s1.out" 2>"$SCRATCH/s1.err"
rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc ($(cat "$SCRATCH/s1.out" "$SCRATCH/s1.err"))"
grep -q "updated 5 combos" "$SCRATCH/s1.out" && ok "message: 5 combos" || bad "message: $(cat "$SCRATCH/s1.out")"
grep -qF "$SB_VIX" "$SCRATCH/s1.out" && ok "message names vix path" || bad "message missing vix path: $(cat "$SCRATCH/s1.out")"
grep -qF "$SB_FACTORY" "$SCRATCH/s1.out" && ok "message names factory path" || bad "message missing factory path: $(cat "$SCRATCH/s1.out")"

specs=$(vix_models_specs)
[[ $specs == "omniroute/auto/best-coding,omniroute/auto/chat,omniroute/auto/coding:cheap,omniroute/auto/noctx,omniroute/static-thrifty" ]] \
  && ok "vix models = 5 combo (非 combo 除外・id 昇順)" || bad "vix specs: $specs"
[[ $(vix_model_field "omniroute/auto/coding:cheap" '.context_window') == 400000 ]] \
  && ok "coding:cheap ctx=400000" || bad "coding:cheap ctx"
[[ $(vix_model_field "omniroute/auto/noctx" 'has("context_window")') == false ]] \
  && ok "noctx: context_window キー無し" || bad "noctx has context_window"
[[ $(vix_model_field "omniroute/static-thrifty" '.context_window') == 1000000 ]] \
  && ok "static-thrifty ctx=1000000" || bad "static-thrifty ctx"

if diff -q <(outside_models "$SCRATCH/providers.original.json") <(outside_models "$SB_VIX") >/dev/null; then
  ok "providers.json: models 配列の外は不変"
else
  bad "providers.json: models の外が変わった"
  diff <(outside_models "$SCRATCH/providers.original.json") <(outside_models "$SB_VIX") | head
fi
jq -e '.notes == "top-level extra key" and (.auth_logins | length == 0)
       and ([.providers[] | select(.id == "other-provider")] | length == 1)
       and ([.providers[] | select(.id == "omniroute")][0].inference.base_url == "http://127.0.0.1:20128/v1")' \
  "$SB_VIX" >/dev/null && ok "notes / auth_logins / 他 provider / base_url 保存" || bad "providers.json の他キーが失われた"
[[ $(stat -c '%a' "$SB_VIX") == 644 ]] && ok "permissions 0644 保持" || bad "perm=$(stat -c '%a' "$SB_VIX")"

[[ $(jq '.combos | length' "$SB_OC") == 5 ]] && ok "opencode JSON 5 combo" || bad "opencode combo count"
[[ $(grep -c '^id = ' "$SB_JCODE") == 5 ]] && ok "jcode block 5 id" || bad "jcode id count=$(grep -c '^id = ' "$SB_JCODE")"
[[ $(grep -cxF '# >>> omniroute-combos (jcode models) >>>' "$SB_JCODE") == 1 ]] \
  && ok "jcode marker 1 組" || bad "jcode marker"
grep -q 'model = "omniroute/static-thrifty"' "$SB_JCODE" && ok "jcode 区間外の本文は残っている" || bad "jcode 区間外が消えた"
[[ $(grep -c '^id = "auto/best-coding"' "$SB_JCODE") == 1 ]] \
  && ok "jcode: 区間外二重定義は削除 (block 内だけに 1 件)" || bad "jcode 二重定義: $(grep -c '^id = "auto/best-coding"' "$SB_JCODE") 件"

FB="http://127.0.0.1:20997/v1"
jq -e --arg b "$FB" --arg h "$V/home/.bin/scripts/omniroute-api-key" '
  .theme == "dark" and
  ([.customModels[] | select(.baseUrl == $b) | .model] | sort) ==
    (["auto/best-coding","auto/chat","auto/coding:cheap","auto/noctx","static-thrifty"] | sort) and
  ([.customModels[] | select(.baseUrl == $b) | .provider]
   | all(. == "generic-chat-completion-api")) and
  ([.customModels[] | select(.baseUrl == $b) | .apiKeyHelper == $h]
   | all) and
  ([.customModels[] | select(.baseUrl == $b) | has("apiKey")] | all(. == false))
' "$SB_FACTORY" >/dev/null && ok "factory: 5 combo に置換 (stale apiKey 消失)" || bad "factory entries: $(jq . "$SB_FACTORY")"

factory_entry_field() { # $1=model, $2=jq path
  jq -r --arg b "$FB" --arg m "$1" '[.customModels[] | select(.baseUrl == $b and .model == $m)][0] | '"$2" "$SB_FACTORY"
}
[[ $(factory_entry_field "auto/coding:cheap" '.maxContextLimit') == 400000 ]] \
  && ok "factory: coding:cheap maxContextLimit=400000" || bad "factory coding:cheap"
[[ $(factory_entry_field "auto/noctx" 'has("maxContextLimit")') == false ]] \
  && ok "factory: noctx は maxContextLimit キー無し" || bad "factory noctx"
[[ $(factory_entry_field "static-thrifty" '.maxContextLimit') == 1000000 \
   && $(factory_entry_field "static-thrifty" '.maxOutputTokens') == 65536 ]] \
  && ok "factory: static-thrifty maxContextLimit / maxOutputTokens" || bad "factory static-thrifty"
jq -e --arg b "http://127.0.0.1:1234/v1" '
  .theme == "dark" and
  ([.customModels[] | select(.baseUrl == $b)] | length) == 1 and
  ([.customModels[] | select(.baseUrl == $b)][0].apiKey == "sk-local")
' "$SB_FACTORY" >/dev/null && ok "factory: theme / ユーザエントリ (local/nunchaku) 温存" \
  || bad "factory の customModels 外が変わった"

echo "=== S2: 再 apply は冪等 ==="
hash_sb >"$SCRATCH/s2.before"
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"already up to date"* ]] && ok "already up to date" || bad "out: $out"
hash_sb >"$SCRATCH/s2.after"
diff -q "$SCRATCH/s2.before" "$SCRATCH/s2.after" >/dev/null && ok "全ファイル byte-identical" || bad "冪等でない"

echo "=== S3: --check 直後は exit 0 ==="
out=$(run_gen --check); rc=$?
[[ $rc == 0 && -z $out ]] && ok "exit 0 / 無出力" || bad "rc=$rc out=$out"

echo "=== S4: vix だけ stale (手で 2 件に戻した状態) ==="
cp "$SCRATCH/providers.original.json" "$SB_VIX"
hash_sb >"$SCRATCH/s4.before"
grep -v "providers.json" "$SCRATCH/s4.before" >"$SCRATCH/s4.others" || true
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"only"* && $out == *"5 combos"* ]] && ok "message: vix only" || bad "out: $out"
specs=$(vix_models_specs)
[[ $specs == "omniroute/auto/best-coding,omniroute/auto/chat,omniroute/auto/coding:cheap,omniroute/auto/noctx,omniroute/static-thrifty" ]] \
  && ok "vix が旧 snapshot 基準で復元 (5 件)" || bad "specs: $specs"
hash_sb >"$SCRATCH/s4.after"
grep -v "providers.json" "$SCRATCH/s4.after" >"$SCRATCH/s4.others.after" || true
diff -q "$SCRATCH/s4.others" "$SCRATCH/s4.others.after" >/dev/null \
  && ok "cache/dsh/opencode/jcode は不変" || bad "他クライアントまで書き換わった"
if diff -q <(outside_models "$SCRATCH/providers.original.json") <(outside_models "$SB_VIX") >/dev/null; then
  ok "providers.json: models の外は不変 (vix only 更新でも)"
else
  bad "vix only 更新で models の外が変わった"
fi

echo "=== S5: --check (vix 同期後) は exit 0 ==="
run_gen --check; [[ $? == 0 ]] && ok "exit 0" || bad "exit != 0"

echo "=== S6: --check は vix だけ stale で exit 2 ==="
cp "$SCRATCH/providers.original.json" "$SB_VIX"
run_gen --check 2>"$SCRATCH/s6.err"; rc=$?
[[ $rc == 2 ]] && ok "exit 2" || bad "rc=$rc"
grep -q "client lists are stale" "$SCRATCH/s6.err" && ok "stale メッセージ" || bad "stderr: $(cat "$SCRATCH/s6.err")"

echo "=== S7: combo 追加で全クライアント更新 ==="
jq '.data += [{"id": "auto/smart", "owned_by": "combo", "context_length": 1000000}]' "$MODELS" >"$MODELS.new" && mv "$MODELS.new" "$MODELS"
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"6 combos"* ]] && ok "6 combos" || bad "out: $out"
specs=$(vix_models_specs)
[[ $specs == *",omniroute/auto/smart"* ]] && ok "vix に auto/smart 追加" || bad "specs: $specs"
[[ $(vix_model_field "omniroute/auto/smart" '.context_window') == 1000000 ]] && ok "auto/smart ctx" || bad "auto/smart ctx"
[[ $(jq '.combos | length' "$SB_OC") == 6 ]] && ok "opencode 6 combo" || bad "opencode count"
[[ $(grep -c '^id = ' "$SB_JCODE") == 6 ]] && ok "jcode 6 id" || bad "jcode count"

echo "=== S8: context の揺れ (1000000 <-> 1048576) ==="
hash_sb >"$SCRATCH/s8.before"
jq '.data |= map(if .id == "static-thrifty" then .context_length = 1048576 else . end)' "$MODELS" >"$MODELS.new" && mv "$MODELS.new" "$MODELS"
out=$(run_gen); rc=$?
# 既存仕様: 揺れは JSON の hysteresis (band 内) で保持されるが、jcode の区間は
# 新 $tmp からテキスト比較するため、値が flip した瞬間は全体更新になる。
# vix はその時「他クライアントと同じ内容」に従う (= fresh 側)。
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"6 combos"* && $out != *"only"* ]] && ok "flip 時は全体更新 (既存 jcode 仕様に従う)" || bad "out: $out"
[[ $(jq '.combos[] | select(.id == "static-thrifty") | .contextWindow' "$SB_OC") == 1048576 ]] \
  && ok "opencode JSON も fresh 値 (1048576)" || bad "opencode JSON の値"
[[ $(vix_model_field "omniroute/static-thrifty" '.context_window') == 1048576 ]] \
  && ok "vix も fresh 値 (1048576) — 他クライアントと一致" || bad "vix static-thrifty ctx=$(vix_model_field 'omniroute/static-thrifty' '.context_window')"
# 安定性: flip 後の同じ値での再実行では、何も (vix 含め) 書き換えない。
hash_sb >"$SCRATCH/s8b.before"
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"already up to date"* ]] && ok "再実行は already up to date (vix も書き換えない)" || bad "out: $out"
hash_sb >"$SCRATCH/s8b.after"
diff -q "$SCRATCH/s8b.before" "$SCRATCH/s8b.after" >/dev/null && ok "全 6 ファイル不変 (churn なし)" || bad "揺れ後に毎回書き換わる"
run_gen --check; [[ $? == 0 ]] && ok "--check も exit 0" || bad "--check exit != 0"

echo "=== S9: providers.json 破損 + 変化なしなら全員維持・skip 注意 ==="
head -c 20 "$SB_VIX" >"$SB_VIX.tmp" && mv "$SB_VIX.tmp" "$SB_VIX"
hash_sb >"$SCRATCH/s9.before"
out=$(run_gen 2>"$SCRATCH/s9.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0 (死なない)" || bad "exit=$rc"
grep -q "vix: .*not JSON with a providers array" "$SCRATCH/s9.err" && ok "skip 注意表示" || bad "stderr: $(cat "$SCRATCH/s9.err")"
hash_sb >"$SCRATCH/s9.after"
diff -q "$SCRATCH/s9.before" "$SCRATCH/s9.after" >/dev/null && ok "何も書いていない" || bad "書き換わった"

echo "=== S10: providers.json 破損中でも combo 追加は他クライアントに反映 ==="
jq '.data += [{"id": "auto/thrifty", "owned_by": "combo", "context_length": 1000000}]' "$MODELS" >"$MODELS.new" && mv "$MODELS.new" "$MODELS"
out=$(run_gen 2>"$SCRATCH/s10.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"7 combos"* ]] && ok "7 combos (opencode 等は更新)" || bad "out: $out"
grep -q "vix: .*not JSON" "$SCRATCH/s10.err" && ok "vix は skip" || bad "vix stderr: $(cat "$SCRATCH/s10.err")"
[[ $(stat -c '%s' "$SB_VIX") == 20 ]] && ok "破損 vix は untouched" || bad "vix が触られた"
[[ $(jq '.combos | length' "$SB_OC") == 7 ]] && ok "opencode 7 combo" || bad "opencode count"
[[ $(grep -c '^id = ' "$SB_JCODE") == 7 ]] && ok "jcode 7 id" || bad "jcode count"

echo "=== S11: providers.json 復旧すると次の実行で vix だけ追いつく ==="
cp "$SCRATCH/providers.original.json" "$SB_VIX"
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"only"* ]] && ok "vix only 更新" || bad "out: $out"
specs=$(vix_models_specs)
[[ $(jq '.providers[] | select(.id == "omniroute") | .models | length' "$SB_VIX") == 7 ]] \
  && ok "vix 7 combo" || bad "specs: $specs"

echo "=== S12: omniroute provider 未登録なら skip ==="
jq 'del(.providers[] | select(.id == "omniroute"))' "$SB_VIX" >"$SB_VIX.tmp" && mv "$SB_VIX.tmp" "$SB_VIX"
hash_sb >"$SCRATCH/s12.before"
out=$(run_gen 2>"$SCRATCH/s12.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
grep -q "vix: .*has no omniroute provider" "$SCRATCH/s12.err" && ok "未登録の注意" || bad "stderr: $(cat "$SCRATCH/s12.err")"
hash_sb >"$SCRATCH/s12.after"
diff -q "$SCRATCH/s12.before" "$SCRATCH/s12.after" >/dev/null && ok "何も書いていない" || bad "書き換わった"

echo "=== S13: providers.json が symlink でもリンク先を書く ==="
jq --argjson m '[
      { "spec": "omniroute/auto/best-coding", "display_name": "best-coding", "context_window": 200000 },
      { "spec": "omniroute/auto/chat", "display_name": "chat", "context_window": 200000 }
    ]' \
  '.providers |= map(if .id == "omniroute" then .models = $m else . end)' \
  "$SCRATCH/providers.original.json" >"$SCRATCH/providers.linked.json"
[[ -s $SCRATCH/providers.linked.json ]] && ok "fixture 準備 OK" || bad "fixture 作成失敗"
rm "$SB_VIX"
ln -s "$SCRATCH/providers.linked.json" "$SB_VIX"
out=$(run_gen 2>"$SCRATCH/s13.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc: $(cat "$SCRATCH/s13.err")"
[[ -L $SB_VIX ]] && ok "symlink は置き換わっていない" || bad "symlink が消えた"
[[ $(readlink -f "$SB_VIX") == "$SCRATCH/providers.linked.json" ]] && ok "リンク先は不変" || bad "リンク先が変わった"
[[ $(jq '.providers[] | select(.id == "omniroute") | .models | length' "$SCRATCH/providers.linked.json") == 7 ]] \
  && ok "リンク先の models が 7 combo に更新" || bad "リンク先が更新されていない"
if diff -q <(outside_models "$SCRATCH/providers.original.json") <(outside_models "$SCRATCH/providers.linked.json") >/dev/null; then
  ok "リンク先: models の外は不変"
else
  bad "リンク先: models の外が変わった"
fi

echo "=== S14: 2.5 倍の context 変化は全員更新 (band 外) ==="
rm "$SB_VIX"
cp "$SCRATCH/providers.linked.json" "$SB_VIX"
hash_sb >"$SCRATCH/s14.vixonly.before"  # vix は 8 combo で同期済みのはず
jq '.data |= map(if .id == "auto/coding:cheap" then .context_length = 1000000 else . end)' "$MODELS" >"$MODELS.new" && mv "$MODELS.new" "$MODELS"
out=$(run_gen); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"7 combos"* && $out != *"only"* ]] && ok "全体更新メッセージ" || bad "out: $out"
[[ $(vix_model_field "omniroute/auto/coding:cheap" '.context_window') == 1000000 ]] \
  && ok "vix coding:cheap ctx=1000000 (2.5x)" || bad "vix coding:cheap ctx=$(vix_model_field 'omniroute/auto/coding:cheap' '.context_window')"

echo "=== S15: 未知オプションは exit 64 ==="
run_gen --bogus >/dev/null 2>&1; [[ $? == 64 ]] && ok "exit 64" || bad "exit != 64"

echo "=== SF1: droid だけ stale (stale エントリ復元) ==="
# factory.original.json は「20997 向け stale エントリ + ユーザエントリ + theme」
# の fixture。これを戻すと omniroute エントリの中身が生成物と食い違う。
cp "$SCRATCH/factory.original.json" "$SB_FACTORY"
hash_sb >"$SCRATCH/sf1.before"
grep -v "settings.json" "$SCRATCH/sf1.before" >"$SCRATCH/sf1.others" || true
out=$(run_gen 2>"$SCRATCH/sf1.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $out == *"only"* && $out == *"7 combos"* && $out == *"$SB_FACTORY"* ]] \
  && ok "message: factory only (7 combos)" || bad "out: $out"
[[ $(factory_entry_field "auto/noctx" 'has("maxContextLimit")') == false ]] \
  && ok "stale エントリが生成物に置き換わった" || bad "stale が残った"
hash_sb >"$SCRATCH/sf1.after"
grep -v "settings.json" "$SCRATCH/sf1.after" >"$SCRATCH/sf1.others.after" || true
diff -q "$SCRATCH/sf1.others" "$SCRATCH/sf1.others.after" >/dev/null \
  && ok "cache/dsh/opencode/jcode/vix は不変" || bad "他クライアントまで書き換わった"
run_gen --check; [[ $? == 0 ]] && ok "再 check は exit 0" || bad "check exit != 0"

echo "=== SF2: settings.json が無いなら customModels だけで作る ==="
rm -f "$SB_FACTORY"
hash_sb >"$SCRATCH/sf2.before"
out=$(run_gen 2>"$SCRATCH/sf2.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc"
[[ $(jq -r 'keys | join(",")' "$SB_FACTORY") == "customModels" ]] \
  && ok "トップレベルは customModels のみ" || bad "keys: $(jq -r 'keys | join(",")' "$SB_FACTORY")"
[[ $(jq '.customModels | length' "$SB_FACTORY") == 7 ]] \
  && ok "7 combo 作成" || bad "count: $(jq '.customModels | length' "$SB_FACTORY")"
[[ $(jq '[.customModels[] | select(.apiKeyHelper == "NOPE")] | length' "$SB_FACTORY") == 0 \
   && $(jq '[.customModels[] | .apiKeyHelper | endswith("/.bin/scripts/omniroute-api-key")] | all' "$SB_FACTORY") == true ]] \
  && ok "apiKeyHelper は omniroute-api-key を指す" || bad "apiKeyHelper"
hash_sb >"$SCRATCH/sf2.after"
grep -v "settings.json" "$SCRATCH/sf2.after" >"$SCRATCH/sf2.others.after" || true
diff -q "$SCRATCH/sf1.others" "$SCRATCH/sf2.others.after" >/dev/null \
  && ok "他クライアントは不変" || bad "他クライアントが変わった"

echo "=== SF3: settings.json が壊れているなら skip して触らない ==="
head -c 20 "$SB_FACTORY" >"$SB_FACTORY.tmp" && mv "$SB_FACTORY.tmp" "$SB_FACTORY"
hash_sb >"$SCRATCH/sf3.before"
out=$(run_gen 2>"$SCRATCH/sf3.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0 (死なない)" || bad "exit=$rc"
grep -q "droid: .*not JSON with a customModels array" "$SCRATCH/sf3.err" \
  && grep -q "not updating droid" "$SCRATCH/sf3.err" && ok "skip 注意表示" \
  || bad "stderr: $(cat "$SCRATCH/sf3.err")"
hash_sb >"$SCRATCH/sf3.after"
diff -q "$SCRATCH/sf3.before" "$SCRATCH/sf3.after" >/dev/null \
  && ok "何も書いていない" || bad "書き換わった"

echo "=== SF4: customModels が配列でないなら skip して触らない ==="
printf '{"theme":"dark","customModels":"oops"}\n' >"$SB_FACTORY"
hash_sb >"$SCRATCH/sf4.before"
out=$(run_gen 2>"$SCRATCH/sf4.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0 (死なない)" || bad "exit=$rc"
grep -q "droid: .*not JSON with a customModels array" "$SCRATCH/sf4.err" && ok "skip 注意表示" \
  || bad "stderr: $(cat "$SCRATCH/sf4.err")"
hash_sb >"$SCRATCH/sf4.after"
diff -q "$SCRATCH/sf4.before" "$SCRATCH/sf4.after" >/dev/null \
  && ok "何も書いていない" || bad "書き換わった"

echo "=== SF5: settings.json が symlink でもリンク先を書く ==="
jq --arg b "$FB" '.customModels = ([.customModels[] | select(.baseUrl != $b)])' \
  "$SCRATCH/factory.original.json" >"$SCRATCH/factory.linked.json"
[[ -s $SCRATCH/factory.linked.json ]] && ok "fixture 準備 OK" || bad "fixture 作成失敗"
rm -f "$SB_FACTORY"
ln -s "$SCRATCH/factory.linked.json" "$SB_FACTORY"
out=$(run_gen 2>"$SCRATCH/sf5.err"); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "exit=$rc: $(cat "$SCRATCH/sf5.err")"
[[ -L $SB_FACTORY ]] && ok "symlink は置き換わっていない" || bad "symlink が消えた"
[[ $(readlink -f "$SB_FACTORY") == "$SCRATCH/factory.linked.json" ]] && ok "リンク先は不変" || bad "リンク先が変わった"
[[ $(jq --arg b "$FB" '[.customModels[] | select(.baseUrl == $b)] | length' "$SCRATCH/factory.linked.json") == 7 ]] \
  && ok "リンク先に 7 combo 追加" || bad "リンク先が更新されていない"
[[ $(jq -r '.theme' "$SCRATCH/factory.linked.json") == "dark" ]] \
  && ok "リンク先: theme 温存" || bad "theme が消えた"

echo "=== S17: サーバ到達不能なら全ターゲット無変更で exit 1 ==="
hash_sb >"$SCRATCH/s17.before"
DEAD_URL="http://127.0.0.1:20996"
out=$(run_gen_at "$DEAD_URL" 2>"$SCRATCH/s17.err"); rc=$?
[[ $rc == 1 ]] && ok "exit 1" || bad "rc=$rc"
grep -q "cannot reach $DEAD_URL/v1/models (existing lists left untouched)" "$SCRATCH/s17.err" \
  && ok "診断は既定の形" || bad "stderr 末尾: $(tail -1 "$SCRATCH/s17.err")"
hash_sb >"$SCRATCH/s17.after"
diff -q "$SCRATCH/s17.before" "$SCRATCH/s17.after" >/dev/null && ok "全 6 ファイル無変更" || bad "到達不能時に書き換えた"

echo "=== S18: --print は JSON を出すだけで何も書かない ==="
hash_sb >"$SCRATCH/s18.before"
out=$(run_gen --print); rc=$?
[[ $rc == 0 ]] && ok "exit 0" || bad "rc=$rc"
jq -e '.combos | type == "array"' <<<"$out" >/dev/null \
  && ok "combos JSON を stdout へ ($(jq '.combos|length' <<<"$out") 件)" || bad "stdout 形式: $(head -c 120 <<<"$out")"
hash_sb >"$SCRATCH/s18.after"
diff -q "$SCRATCH/s18.before" "$SCRATCH/s18.after" >/dev/null && ok "全 6 ファイル無変更" || bad "--print が書き込んだ"

echo "=== S19: 同時実行ストーム (2 サーバ × 3 並列 × 3 ラウンド) ==="
# timer 実行中に手動実行が重なる状況をモデル化。2 サーバは「combo 追加が fetch 間に
# 入った」状況 (片方は parallel-a を見て、もう片方は parallel-b を見る)。
jq '.data |= map(if .id == "auto/coding:cheap" then .context_length = 1000000 else . end) | .data += [{"id":"auto/parallel-a","owned_by":"combo","context_length":900000}]' \
  "$MODELS" >"$SCRATCH/modelsA.json"
jq '.data |= map(if .id == "auto/coding:cheap" then .context_length = 1000000 else . end) | .data += [{"id":"auto/parallel-b","owned_by":"combo","context_length":900000}]' \
  "$MODELS" >"$SCRATCH/modelsB.json"
node "$SCRATCH/server.js" 20994 "$SCRATCH/modelsA.json" & SA=$!
node "$SCRATCH/server.js" 20995 "$SCRATCH/modelsB.json" & SB=$!
sleep 0.5
storm_fail=0
for round in 1 2 3; do
  pids=()
  for i in 1 2 3; do (run_gen_at "http://127.0.0.1:20994" >"$SCRATCH/storm.a$i.$round" 2>&1; echo $? >"$SCRATCH/stormrc.a$i.$round") & pids+=("$!"); done
  for i in 1 2 3; do (run_gen_at "http://127.0.0.1:20995" >"$SCRATCH/storm.b$i.$round" 2>&1; echo $? >"$SCRATCH/stormrc.b$i.$round") & pids+=("$!"); done
  wait "${pids[@]}"
done
ok_rc=0; bak_rc=0; bad_rc=0
for f in "$SCRATCH"/stormrc.*; do
  rc=$(cat "$f")
  case $rc in
    0) ok_rc=$((ok_rc+1)) ;;
    1) if grep -q "cp: skipping file" "${f/stormrc./storm.}"; then bak_rc=$((bak_rc+1)); else bad_rc=$((bad_rc+1)); echo "FAIL: ${f#"$SCRATCH"/} rc=1 予期しない失敗:"; tail -2 "${f/stormrc./storm.}"; fi ;;
    *) bad_rc=$((bad_rc+1)); echo "FAIL: ${f#"$SCRATCH"/} rc=$rc" ;;
  esac
done
ok "storm 18 実行: 成功 $ok_rc / .bak 衝突のみ $bak_rc / その他失敗 $bad_rc"
[[ $bad_rc == 0 ]] || { bad "同時実行で破損系エラーが発生"; storm_fail=1; }
# mv 系エラー (取り替えっ子) が一切出ていないことを直接検証
if grep -l "cannot stat\|cannot create\|refusing to write\|cannot move" "$SCRATCH"/storm.* >/dev/null 2>&1; then
  bad "取り替えっ子系エラーが残存:"; grep -h "cannot stat\|cannot create\|refusing to write\|cannot move" "$SCRATCH"/storm.* | head -3
  storm_fail=1
else
  ok "取り替えっ子系エラー (mv/install/refusing) はゼロ"
fi
# ターゲット完全性
all_ok=1
for t in "$SB_CACHE" "$SB_DSH" "$SB_OC"; do
  jq -e 'type == "object" and (.combos | type == "array")' "$t" >/dev/null 2>&1 \
    || { bad "storm 後に $t が壊れた"; all_ok=0; }
done
[[ $(grep -cxF '# >>> omniroute-combos (jcode models) >>>' "$SB_JCODE") == 1 \
   && $(grep -cxF '# <<< omniroute-combos (jcode models) <<<' "$SB_JCODE") == 1 ]] \
  || { bad "storm 後に jcode マーカーが壊れた"; all_ok=0; }
grep -q 'model = "omniroute/static-thrifty"' "$SB_JCODE" \
  || { bad "storm 後に jcode 区間外が消えた"; all_ok=0; }
jq -e . "$SB_VIX" >/dev/null 2>&1 || { bad "storm 後に vix providers.json が壊れた"; all_ok=0; }
jq -e 'type == "object" and (.customModels | type) == "array"' "$SB_FACTORY" >/dev/null 2>&1 \
  || { bad "storm 後に droid settings.json が壊れた"; all_ok=0; }
jq -e '.theme == "dark" and ([.customModels[] | select(.baseUrl == "http://127.0.0.1:1234/v1" and .apiKey == "sk-local")] | length) == 1' \
  "$SB_FACTORY" >/dev/null 2>&1 || { bad "storm 後に factory の theme / ユーザエントリが消えた"; all_ok=0; }
diff -q <(outside_models "$SCRATCH/providers.original.json") <(outside_models "$SB_VIX") >/dev/null \
  || { bad "storm 後に vix の models の外が変わった"; all_ok=0; }
[[ $all_ok == 1 ]] && ok "storm 後も全ターゲット有効 (マーカー 1 組・vix 領域外不変)"
# 自己修復: 1 回の逐次実行で全 JSON 配布先が一致し --check が 0 に戻る
heal_out=$(run_gen_at "http://127.0.0.1:20994"); heal_rc=$?
[[ $heal_rc == 0 ]] && ok "heal 実行 exit 0" || bad "heal rc=$heal_rc: $heal_out"
run_gen_at "http://127.0.0.1:20994" --check; heal_check=$?
[[ $heal_check == 0 ]] && ok "heal 後 --check exit 0" || bad "heal 後 --check rc=$heal_check"
cmp -s "$SB_CACHE" "$SB_DSH" && cmp -s "$SB_CACHE" "$SB_OC" \
  && ok "cache == dsh == opencode (自己修復済)" || bad "storm の divergence が修復されていない"
[[ $storm_fail == 0 ]] && ok "S19 全体: 破損ゼロ・自己修復確認" || bad "S19 で問題検出"
kill $SA $SB 2>/dev/null; wait $SA $SB 2>/dev/null

echo "=== S20: fetch 側ガード (異常レスポンス 4 形) ==="
# skill "Fetch-side guard" の manual 測定を自動化。悪い body でも HTTP 200 なら
# curl は成功するので、リトライを通過して JSON 形状ガード → die に到達する。
# 全 case: exit 1・意図した診断・裸の jq エラー (exit 5 退化) なし・全 5 target 無変更。
fetch_guard_case() { # $1=port $2=bad body file $3=期待 stderr 断片 $4=case 名
  node "$SCRATCH/server.js" "$1" "$2" & local s=$!
  sleep 0.4
  hash_sb >"$SCRATCH/fg.before"
  out=$(run_gen_at "http://127.0.0.1:$1" 2>"$SCRATCH/fg.$4.err"); local rc=$?
  kill $s 2>/dev/null; wait $s 2>/dev/null
  [[ $rc == 1 ]] && ok "$4: exit 1" || bad "$4: rc=$rc ($out)"
  if [[ -n $3 ]]; then
    grep -qF -- "$3" "$SCRATCH/fg.$4.err" \
      && ok "$4: 診断は意図した文" || bad "$4: stderr: $(tail -2 "$SCRATCH/fg.$4.err")"
  fi
  if grep -q "Invalid numeric literal\|Cannot index" "$SCRATCH/fg.$4.err"; then
    bad "$4: 裸の jq エラー (exit 5 退化)"
  else
    ok "$4: 裸の jq エラーなし"
  fi
  hash_sb >"$SCRATCH/fg.after"
  diff -q "$SCRATCH/fg.before" "$SCRATCH/fg.after" >/dev/null \
    && ok "$4: 全 6 ファイル無変更" || bad "$4: 異常 body で書き換えた"
}
# 4 形を順に立ち上げて実行 (各 case ごとに server を起動して即 kill)。
echo '<html><body>proxy error</body></html>' >"$SCRATCH/bad-html.json"
fetch_guard_case 20993 "$SCRATCH/bad-html.json" "did not return an OpenAI-style {data: [...]} body" html
echo '{"data":{}}' >"$SCRATCH/bad-notarray.json"
fetch_guard_case 20992 "$SCRATCH/bad-notarray.json" "did not return an OpenAI-style {data: [...]} body" data-not-array
printf '{"data":[]}\n{"data":[]}' >"$SCRATCH/bad-concat.json"
fetch_guard_case 20991 "$SCRATCH/bad-concat.json" "" concat
echo '{"data":[]}' >"$SCRATCH/bad-empty.json"
fetch_guard_case 20990 "$SCRATCH/bad-empty.json" "returned no combos" empty-data
concat_msg=$(tail -1 "$SCRATCH/fg.concat.err" 2>/dev/null || echo)
echo "(concat case の実際の診断: ${concat_msg:-<なし>})"


echo "=== S16: 実ファイルへの漏れはない ==="
hash_real >"$SCRATCH/real.after"
if diff -q "$SCRATCH/real.before" "$SCRATCH/real.after" >/dev/null; then
  ok "実環境の 6 ファイルは不変"
else
  bad "実ファイルが変わった:"
  diff "$SCRATCH/real.before" "$SCRATCH/real.after"
fi
# 生成物・テンポラリも sandbox 外に出ていないか (一時ファイル名は .new.$<pid> 形式)
ls "$HOME"/.vix/providers.json.new* 2>/dev/null && bad "~/.vix に .new 残留" || ok ".new の残留なし"
ls "$HOME"/.factory/settings.json.new* 2>/dev/null && bad "~/.factory に .new 残留" || ok ".new の残留なし (factory)"

echo
if [[ $fail == 0 ]]; then
  echo "ALL PASS"
else
  echo "FAILURES PRESENT"
fi
exit $fail
