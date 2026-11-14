# weave-os router

ローカルで動く LLM モデルルーター。クライアントは `http://127.0.0.1:18080` を
指し、ルーターがリクエストごとに実行モデルを決めて上流へ転送する。

- 上流: [weave-os/router](https://github.com/weave-os/router) (flake 入力
  `weave-router`、タグ `router-v0.2.28` にピン留め)
- 常駐: `weave-os.nix` が定義する systemd ユーザーユニット `weave-os.service`
  (docker compose: postgres + pubsub エミュレータ + server)
- 上流プロバイダ: OmniRoute (`secrets/weave-os.env` の `OPENROUTER_*`)
- 上流 URL: **`http://omniroute:20128/v1`**。ルーターは docker コンテナで動く
  ため、`127.0.0.1:20128` はコンテナ自身の loopback を指してしまい届かない。
  compose の `server` だけが外部ネットワーク `omniroute` に参加する
  (`omniroute.nix` が `external: true` / `name = "omniroute"` で宣言)。
  postgres と pubsub は `default` のまま。

## 起動 / 確認

```sh
systemctl --user status weave-os.service
curl -s http://127.0.0.1:18080/health    # {"status":"ok"}
curl -s http://127.0.0.1:18080/readyz    # {"status":"ok"}
```

**異常時の挙動 (検証済み)** — サーバ・postgres・pubsub-emulator のいずれも
クラッシュ (プロセス強制終了) で **1〜3秒に自動復帰**する
(`restart: unless-stopped`。postgres はボリューム `weave-os_router_postgres_data`
にデータが残るためキー等も無傷)。一方 `docker stop` / `docker kill` で**手動**停止
した場合はポリシーが効かず**復帰しない** (service は "active" のままなので
見かけ上の稼働になる)。手動で止めたときは
`systemctl --user restart weave-os.service` で戻すこと。
コンテナの docker ログは `json-file` で **10m×3ファイルに回転**する
(無制限に増えない)。

ログは `journalctl --user -u weave-os.service` と
`docker logs weave-os-server-1` (リクエストごとの `decision_model` /
`decision_reason` が入る)。non-stream 応答には `X-Router-Cost-Usd` などの
コスト/決定ヘッダも付く。

## ルーターキー (rk_...)

`~/.local/share/weave-os/seed.sh` を実行すると新しい `rk_...` キーを発行して
**一度だけ**表示する (発行は冪等ではなく、DB にキーが増える)。

```sh
~/.local/share/weave-os/seed.sh
```

疎通確認:

```sh
curl -s -H 'Authorization: Bearer rk_...' http://127.0.0.1:18080/validate
```

### `invalid_key` で全クライアントが 401 になったとき

`/validate` が `{"error":"invalid_key"}` を返すなら、その `rk_...` は DB に
無い (= 失効・別キーへの差し替え)。上流キー切れ (`api_key_expired`) とは
別物で、この場合は `/validate` 自体が 401 になる。

DB は平文を保持せずハッシュだけを持つ。`router.model_router_api_keys` を
見ても `key_prefix` / `key_suffix` しか分からないので、**表示し損ねた
キーは復元できない**。ダッシュボード (`/ui`) の rotate は旧キーを
`deleted_at` で論理削除して新しい平文を一度だけ表示するため、その場で
`sops` に書かないと全クライアントが黙って死ぬ (2026-11 に実際に踏んだ)。

復旧は管理 API でガワだけ発行するのが速い。パスワードは sops から読む
(シェル履歴に残さない)。

```sh
cd ~/.ghq/github.com/Comamoca/dotfiles
nix shell nixpkgs#sops -c sops -d secrets/weave-os.env > /tmp/wo.env   # chmod 600
PW=$(sed -n 's/^ROUTER_ADMIN_PASSWORD=//p' /tmp/wo.env)
curl -s -c /tmp/jar -X POST http://127.0.0.1:18080/admin/v1/auth/login \
  -H 'content-type: application/json' \
  --data-binary "$(jq -cn --arg p "$PW" '{password:$p}')"      # {"ok":true,...}
curl -s -b /tmp/jar -X POST http://127.0.0.1:18080/admin/v1/keys \
  -H 'content-type: application/json' \
  -d '{"name":"sops-weave-os.env (all agents)","scope":"routing"}' \
  -o /tmp/newkey.json    # {"key":{...},"token":"rk_..."}
```

`token` を `sops set` で `WEAVE_ROUTER_KEY` に入れ、`home-manager switch`
→ 下記の「反映漏れ」を潰す。管理 API は `rk_...` を受け付けない
(データプレーンキーで新しいキーを発行できないよう `WithAdminOnly`) ので、
ログインクッキーが必要。

### ローテーション後の反映漏れ (全部のクライアントに効かせる)

`/run/user/1000/weave-os.env` を更新しただけでは届かない場所が 3 つある。

1. **systemd ユーザーマネージャの環境変数** — `opencode-server.service` は
   `EnvironmentFile` を持たず、マネージャから継承した `WEAVE_ROUTER_KEY` を
   使う。ログイン時の値が残るので
   `systemctl --user set-environment WEAVE_ROUTER_KEY="$K"` してから
   `systemctl --user restart opencode-server`。
2. **`~/.omnigent/secrets.json`** — `home.activation.omnigentSecret` が env
   ファイルから流し込むが、activation が sops-nix より先に走ると古い値が
   入る。`grep -c -- "$K" ~/.omnigent/secrets.json` が 0 なら
   `OMNIGENT_DISABLE_KEYRING=1 OMNIGENT_CONFIG_HOME=~/.omnigent \
   omni-secret omniroute "$K"` で入れ直し、`systemctl --user restart omnigent`。
3. **起動中プロセスの env** — `vixd` / `dsh-web` / `omnigent` /
   `opencode-server` は起動時に読むので再起動する。
   `tr '\0' '\n' < /proc/$(systemctl --user show -p MainPID --value vixd)/environ`
   で実際に入っている値を確認できる。端末のシェルも起動時の export を
   保持するので、maki / jcode / dsh (CLI) は**新しい端末**で使う。

`bin/scripts/weave-router/check --all` が配線 (51 ok)、`--routes` が実ターン
(1 リクエスト) を確認する。`--router` はキーの**存在**しか見ないので、
キーが DB にあるかは `/validate` で判定する。

## 上流キー (OmniRoute) のローテーション

`secrets/weave-os.env` の `OPENROUTER_API_KEY` は変数名が紛らわしいが中身は
OmniRoute の API キー (変数名は互換性のため変えていない)。これが失効・無効化
されると **ルーターキーは無傷なのに全クライアントが上流の 401 で落ちる**。

**症状** — `/v1/chat/completions` も `/v1/messages` も上流の認証エラーを
そのまま返す。クライアント側の `rk_...` は有効 (`/validate` で `valid: true`)
なので、クライアントの配線を疑わないこと。旧 OpenCode Go 上流では次の
`api_key_expired` だった。

```json
{"error":{"type":"authentication_error","code":"api_key_expired",
 "message":"This API key has expired. Create a new API key in OpenCode Console ..."}}
```

**ローテーション手順** — OmniRoute 側で新しいキーを発行し、シェル履歴に
残らないようファイル経由で `OPENROUTER_API_KEY` に上書きする。

```sh
cd ~/.ghq/github.com/Comamoca/dotfiles
# 事前に新しい上流キーを /tmp/weave-upstream-key に保存しておく
t=$(mktemp)
printf '%s' "\"$(cat /tmp/weave-upstream-key)\"" > "$t"
# sops set は in-place で書き換える (stdout への出力は無い)
nix shell nixpkgs#sops -c sops set --value-file secrets/weave-os.env \
  '["OPENROUTER_API_KEY"]' "$t"
rm -f "$t" /tmp/weave-upstream-key
home-manager switch --flake .#Home --impure   # sops-nix の格納コピーを更新
systemctl --user restart weave-os.service     # 上流キーは起動時に読まれる
```

**クライアント側の鍵は変えなくてよい** — `rk_...` はルーターの DB にあり、
上流キーとは別。クライアントは `/run/user/1000/weave-os.env` を
`WEAVE_ROUTER_KEY` として読むだけ (opencode はプラグイン、dsh は `apiKeyEnv`、
droid は helper script、maki は `fish.nix` の export) なので、上流キーの
ローテーションで触る場所は無い。

**注意** — sops-nix は **switch 時の Nix ストアへ取り込んだ暗号ファイル**を
復号する。`systemctl --user start sops-nix.service` を実行しても格納コピーは
変わらず、再起動すると古いキーに戻ってしまう。必ず `home-manager switch` を
通すこと。緊急時に即時反映したいときは
`sops -d secrets/weave-os.env > ~/.config/sops-nix/secrets/weave-os`
(権限 400) で手動復号してからサービスを再起動する。

**ロールバックの罠** — `home-manager rollback` でローテーション前の
generation へ戻すと、その generation が持つ暗号ファイル (期限切れキー) を
sops-nix が復号し直し、ルーターが再び `api_key_expired` になる。
ロールバックした場合は generation を戻すか、ローテーション手順をやり直すこと。

**docker kill の注意** — `docker kill weave-os-server-1` は
`restart: unless-stopped` の保護対象外で、**自動復帰しない**
(`docker stop` と同様、ドキュメント冒頭の既知の挙動)。
`systemctl --user restart weave-os.service` で戻すこと。

## 配線済みのクライアント

次の 8 クライアントすべてで、weave が **既定プロバイダ**になっている。
どれもルーターキー (`WEAVE_ROUTER_KEY`) と `ROUTER_MODEL_ID_MAP` の
   カタログ ID (後述の auto + 7 個) だけを使い、コンボ (`auto/*`,
   `static-thrifty`)
は使わない。既定モデルは接頭辞の有無を除き全クライアント共通で
`auto` (cluster スコアラーによる自動選択。ルーターの REQUEST model は
advisory なので、これで全候補からの自動ルーティングになる)。

| クライアント | 設定ファイル | 既定モデル | 認証 | 反映方法 |
| --- | --- | --- | --- | --- |
| opencode | `config/opencode/opencode.json` + `config/opencode/plugins/weave-key.ts` | `weave/auto` | プラグインが `provider.weave` にだけ `WEAVE_ROUTER_KEY` を注入 | opencode 再起動 |
| omo | `config/omo/omo.jsonc` | `weave/auto` (エージェント毎) | `WEAVE_ROUTER_KEY` | opencode 再起動 |
| dsh | `config/dsh/omniroute-provider.yml` (参照用) + `~/.dsh/profiles/*/cordis.patch.yml` | `auto` | `apiKeyEnv: WEAVE_ROUTER_KEY` | 新セッション |
| jcode | `~/.jcode/config.toml` の `[providers.weave]` + `~/.config/jcode/weave-os.env` (symlink) | `auto` | `WEAVE_ROUTER_KEY` | 新セッション |
| vix | `~/.vix/providers.json` の `weave` | 接頭辞 `weave/` で選択。`models` は auto-compaction 用の文脈長。settings.json の `model` も `weave/auto` | `WEAVE_ROUTER_KEY` | `systemctl --user restart vixd` |
| droid | `~/.factory/settings.json` の `customModels` (8 件) | `custom:auto` (`sessionDefaultSettings`) | `apiKeyHelper: ~/.bin/scripts/weave-api-key` | モデル解決ごとに読む (再起動不要) |
| maki | `config/maki/providers.toml` の `[weave]` | `weave/auto` | `api_key_env = "WEAVE_ROUTER_KEY"` | 新セッション |
| omnigent | `omnigent.nix` | `auto` | `WEAVE_ROUTER_KEY` | `systemctl --user restart omnigent` |

補足:

- dsh のプロファイルは `acp` `headless` `tui` `web` `dsh-tui` の 5 つ。
  `dsh-tui` は空パッチだったので、`--client dsh` が通る最小エントリを足した。
- jcode は `default_provider = "weave"`。`~/.jcode/config.toml` の omniroute
  用マーカーブロックは generator の持ち物なので触らない。
- maki は `providers.toml` の tier (`weak` / `medium` / `strong` /
  `compaction`) をカタログ ID で割り当てる。平文キーは置かず、`fish.nix` が
  sops の env ファイルから `WEAVE_ROUTER_KEY` を export する。
- omnigent のプロバイダ名は `omniroute` のまま (`pkgs/omnigent` に
  ハードコード)。base URL だけ weave の 18080 を指す。
- opencode は `omniroute` と `ollama` のプロバイダも残してある。明示的に
  切り替えれば使える (自動フォールバックではない。後述)。

## 未配線のクライアント

意図的に weave を通していない。`npx @weave-os/router off --<target>` /
`--uninstall --<target>` で切り離した状態を保つ。

- **Claude Code**: 次節の Threads 衝突で一部ターンが 400 / 404 になる。
  Claude 系の行は Anthropic 直結へ流れるため、OmniRoute 経由にもならない。
- **pi**: `pi -p` がモデル解決 (`GET /v1/models`) で止まる既知の癖
  (「既知の罠」参照)。対話 TUI は動くが、非対話はハングする。昇格ハンドオフ
  (`POST /v1/route/handoff`) は `ROUTER_PI_HANDOFF_SECRET` (≥32 bytes、
  `secrets/weave-os.env`) が無いと 503。
- **codex**: リポジトリ方針でプロバイダ / モデルを pin しない。
- **aider**: 別系統の直結構成を使っている。

## 既知の罠

1. **認証ヘッダがエンドポイントで違う**: `/v1/chat/completions` は
   `Authorization: Bearer rk_...`、`/v1/messages` は `x-api-key: rk_...`。
2. **`/v1/models` は使えない**: ルーターの `/v1/models` は Anthropic への
   パススルーで、`rk_...` をそのまま上流へ転送するため 401 になる。モデル
   一覧の取得に使わない (`pi -p` のハングもこれ)。
3. **`/v1/route` はプレビュー**: 常にクラスタの選択を返し、リクエストの
   `model` を無視する。ルーティングの検証に使わない。
4. **リクエストの `model` は助言**: 実ターンではクラスタのスコアラーが決める。
   固定できるのは `x-weave-force-model: <catalog id>` だけで、カタログ外の ID は
   HTTP 400 で拒否される。
5. **probe 罠**: `max_tokens <= 4` は probe ターンと判定され、
   `z-ai/glm-5.3-flash` にハードピンされる。title 生成と compaction も
   同じハードピンに入る。スモークテストは必ず `max_tokens >= 8`。

## フォールバック

ルーターが落ちたときに設定だけで OmniRoute へ自動フォールバックする構成は
**ほぼ取れない**。weave は `rk_...` とカタログ ID、OmniRoute は
`OMNIROUTE_API_KEY` と raw ID を要求し、リクエスト時に両方を書き換えられる
クライアントが無いため。例外は omo の `fallback_models` で、プロバイダ名 +
モデルを指定できる唯一の仕組み。omo は `weave/<catalog id>` を数段並べ、
最後に `omniroute/<raw id>` を 1 つだけ置く。

それ以外は fail fast する。切り替えは手動:

- `off` が使えるクライアント (Claude Code / pi / codex / opencode) は
  `npx @weave-os/router off --<target>`。
- 手で配線したクライアント (dsh / jcode / vix / droid / maki / omnigent) は
  設定のバックアップを戻す。

## 検証ハーネス

`bin/scripts/weave-router/check` が読み取り専用で配線を検査する。設定は
書き換えず、秘密値も一切出力しない。

```sh
bin/scripts/weave-router/check --all          # 全部 (現在 46 ok / 0 FAIL)
bin/scripts/weave-router/check --router       # 稼働 + 上流 URL + キーの有無
bin/scripts/weave-router/check --map-values   # map の各値が OmniRoute で 200 か
bin/scripts/weave-router/check --routes       # 実ターン 1 回 (max_tokens=8)
bin/scripts/weave-router/check --client vix   # 1 クライアントだけ
```

`--client` は `opencode` `omo` `omnigent` `dsh` `jcode` `vix` `droid` `maki`。
`--routes` は `X-Router-Model` がカタログ ID であること、`X-Router-Decision`
が `probe_hard_pin` でないことまで見る。要求モデルは無視されるので、応答に
エコーされた `model` は検証しない。

`--map-values` は到達可能性を **1 トークンの `chat/completions` 呼び出し**で
確認する (素の上流 ID は `GET /v1/models` で 404 になるため、代替手段は無い)。
HTTP 402 は失敗ではなくスキップ扱いで、理由に「upstream credits exhausted」
が出る。

## ルーター側のローカル設定 (`weave-os.nix`)

1. **ソースパッチ (`x-opencode-session` 注入ほか)**
   注入パッチは OpenCode Go 向けに書いたもの。上流が OmniRoute になった今は
   このヘッダを無視するので実質 no-op (無害) だが、パッチは残してある。
   現在は 9 箇所の `--replace-fail` + jq パッチ (ロスターのクローン) で、
   タグを上げて置換対象が変わるとビルドが落ち、パッチの再確認を促す
   (`internal/providers/openaicompat/client.go` と
   `internal/proxy/service.go` ほか)。

   `--replace-fail` に含まれるのは:
   - `internal/router/*` カタログでの `z-ai/glm-5.3-flash` 行への
     `ProviderOpenRouter` 追記 (同梱のカタログは DeepInfra / Makora /
     Together / Wafer / Fireworks しか束ねていないため、map が効かない)
   - カタログへの `qwen/qwen3.8-flash` 新規行の追加
     (v0.2.28 / v0.2.36 どちらにも無い)。これも最初から OpenRouter
     バインディング付きで入れる
   - `moonshotai/kimi-k2.7` と `z-ai/glm-5.3` 行への `ProviderOpenRouter`
     追記 (パッチ6/7。どちらも Fireworks バインディングしか持たない)
   - カタログへの `moonshotai/kimi-k3.1-pro` 新規行の追加 (パッチ8。
     上流カタログに存在しないため OpenRouter バインディングのみで入れる)

2. **`ROUTER_MODEL_ID_MAP`**
   カタログ ID を OmniRoute の raw ID へ書き換える。OmniRoute は OpenRouter
   形式の `vendor/model` を解釈しないため、無いと上流が 400 を返す。左辺が
   そのままクライアントが指定できるカタログ ID になる。

   候補集合は **auto + 7 モデル**。`auto` は擬似カタログ ID: ルーターの
   REQUEST model は advisory のため、これを既定にすると cluster スコアラーが
   全候補から自動選択する (OpenRouter 経由で送信されることはない)。上流値は
   プレフィックス無しのモデル名で、OmniRoute が直接解決する (全値の 200 を
   `bin/scripts/weave-router/check --map-values` で実測):

   | カタログ ID | 上流 ID | 単価 in/out (per 1M) |
   | --- | --- | --- |
   | `auto` | `deepseek-v4.1-flash` (到達性確認用) | — |
   | `deepseek/deepseek-v4.1-flash` | `deepseek-v4.1-flash` | $0.30 / $1.20 |
   | `z-ai/glm-5.3-flash` | `glm-5.3-flash` | $0.15 / $0.50 |
   | `qwen/qwen3.8-flash` | `qwen3.8-flash` | $0.15 / $0.47 |
   | `deepseek/deepseek-v4-pro-0813` | `deepseek-v4-pro` | $0.66 / $1.98 |
   | `z-ai/glm-5.3` | `glm-5.3` | $1.40 / $4.40 |
   | `moonshotai/kimi-k2.7` | `kimi-k2.7-code` | $0.95 / $4.00 |
   | `moonshotai/kimi-k3.1-pro` | `kimi-k3.1-pro` | $2.00 / $10.00 |

   v4-pro (bare) は retired 0423 ビルドで TierUnknown のため使わない
   (TierMid の 0813 を代わりに登録)。

3. **`ROUTER_EXCLUDED_MODELS`**
   OpenRouter バインディングを持つ残りの 21 カタログ ID を列挙して排除し、
   map 外のモデルがルーティングされないよう閉じている
   (`moonshotai/kimi-k2.7` と `z-ai/glm-5.3` はパッチ6/7 で OpenRouter
   バインディングを追加したため除外から外してある)。

4. **候補集合 (ロスターのクローン)**
   スコアラーは v0.75 ロスターに載っているモデルしか選ばない。そこで
   `weave-os.nix` の jq パッチが
   `internal/router/cluster/artifacts/v0.75/model_registry.json` に
   ドナー行のクローンを追加する (`model_features.json`
   `model_axes.json` `quality_means.json` も同様):

   | 追加するモデル | クローン元 (ドナー) |
   | --- | --- |
   | `deepseek/deepseek-v4.1-flash` | `deepseek/deepseek-v4-flash` |
   | `z-ai/glm-5.3-flash` | `z-ai/glm-5.2` |
   | `qwen/qwen3.8-flash` | `qwen/qwen3.7-plus` |
   | `deepseek/deepseek-v4-pro-0813` | `deepseek/deepseek-v4-pro` |
   | `z-ai/glm-5.3` | `z-ai/glm-5.2` |
   | `moonshotai/kimi-k3.1-pro` | `moonshotai/kimi-k2.7` |

   `moonshotai/kimi-k2.7` はドナー自身がロスター在籍のためクローン不要。

   クローンはドナーのルーティング特性を引き継ぐ。強制のないトラフィックは、
   低ティアでコスト最適なドナー `deepseek/deepseek-v4.1-flash` に落ちるのが
   実運用上の帰結。残りのモデルは `x-weave-force-model` と、対応する
   クライアントでのモデル指定で選べる。(auto は擬似 ID のため force 先には
   なれない: カタログ ID でないと 400 になる)。

5. **ハードピン**
   probe / タイトル生成 / compaction ターンは
   `z-ai/glm-5.3-flash` (プロバイダ `openrouter`) にハードピンされる
   (`ROUTER_HARD_PIN_MODEL` / `ROUTER_HARD_PIN_PROVIDER`)。ピン先の
   カタログ行は既定で OpenRouter バインディングを持たないため、
   ソースパッチで `ProviderOpenRouter` を追加してある
   (v0.2.28 / v0.2.36 どちらのカタログにも無い新規行)。
   コード既定のプロバイダは `anthropic` だが、この環境では資格情報が無い。

6. **Anthropic ベースラインフェイルオフの認証ゲート**
   ルーティング先 (OmniRoute) が失敗すると、ルーターは要求モデルを
   Anthropic で再試行する。リクエスト元が Anthropic の資格情報を持っていない
   クライアント (jcode など) では、その再試行がルーターキーを x-api-key
   として上流へ渡し、401 がそのまま返って本来のエラーも隠れる。
   `internal/proxy/service.go` の `baselineViable` に
   「Anthropic へ出せる資格情報が在る」条件を足してある。Anthropic 資格を
   持つクライアントだけが従来どおりフォールバックできる。

7. **`WV_CAPTURE_CONTENT=hashed`** (原因調査時だけ入れる一時設定)
   上流エラーの本文 (`body_preview`) をログに出すための設定。`hashed` でも
   `... start` 系ログ行の `prompt_preview` に先頭約200文字が入るので、
   調査が終わったら設定を削除して `off` に戻すこと (container 再作成で
   これまでのログも捨てられる)。調査に使った手順は下の節を参照。

## 既知の問題: Claude Code の Threads とルーターの衝突

**症状** — Claude Code をルーター経由で使うと、まれに Anthropic 上流から
400 / 404 が返る (2026-10-08 の約90分で6件、うち2件は Claude Code 側に
「selected model ... may not exist」という合成エラーとして表示)。以降のターンは
続行できる (再試行で通る)。

**原因 (WV_CAPTURE_CONTENT=hashed で本文を取得して特定)** — Claude Code は
Anthropic の **Threads** 機能 (`previous_message_id`) を使うが、ルーターは
ターンごとに `model` / `system` / `thinking` / `anthropic-beta` /
`cache_control` を書き換える (モデル選択・planner のスイッチ・beta の自動付与)。
結果、Anthropic 側のスレッド指紋と一致しなくなり:

```json
{"type":"invalid_request_error","message":"thread: the request does not match
the stored Thread for the requested `previous_message_id`; differing field(s):
anthropic-beta, cache_control, ..., model, ..., system, thinking. ...",
 "details":{"error_code":"thread_fingerprint_mismatch"}}
```

`previous_message_id` が参照するスレッドが無い場合は404で返る。
ルーター v0.2.28 には Threads 概念自体が無い (`previous_message_id` の参照ゼロ)
ので、設定では解消できない。当方のパッチ (上流ヘッダ注入・フェイルオフの
ゲート) は Anthropic 経路に触れていない。

**影響範囲** — 対話セッションの一部ターンのみ。単発の `claude -p` では発生しない
(スレッドが作られないため)。weave を通さないクライアントは無関係。

**回避** — Claude Code はこの理由で配線していない (「未配線のクライアント」
参照)。再接続したいときだけ次を使う (設定は残る):

```sh
npx @weave-os/router off --claude    # Claude Code を直結に戻す
npx @weave-os/router on --claude     # 再開
```

上流で Threads 対応が入ったらタグを上げてパッチ6つを再確認すると解消見込み。

### リビルド手順

`weave-os.nix` のカタログ ID やロスターのクローンを変えたときは、
compose ファイルの再構築と `server` コンテナの作り直しが必要
(`home-manager switch` 無しで反映する。今回もこの手順で適用した):

```sh
ln -sfn "$(nix build --no-link --print-out-paths \
  '.#homeConfigurations."Home".config.home.file.".local/share/weave-os/docker-compose.yml".source')" \
  ~/.local/share/weave-os/docker-compose.yml   # home-manager switch でも同じ結果
DOCKER_HOST=unix://$XDG_RUNTIME_DIR/docker.sock \
  docker compose -f ~/.local/share/weave-os/docker-compose.yml build server
DOCKER_HOST=unix://$XDG_RUNTIME_DIR/docker.sock \
  docker compose -f ~/.local/share/weave-os/docker-compose.yml up -d --force-recreate server
```

`up -d --force-recreate server` で再作成するのは `server` だけ
(postgres と pubsub エミュレータは既存のものを使い続ける)。
`systemctl --user restart weave-os.service` でも同じ効果がある。

## Web ダッシュボード (ログイン)

`http://127.0.0.1:18080/ui` (ルート `/` はここへ 302)。管理パスワードは
`ROUTER_ADMIN_PASSWORD` が無いとログイン自体が 503 (`admin_login_disabled`)
になる。当方は `secrets/weave-os.env` (sops) に設定済みで、値の参照は:

```sh
nix shell nixpkgs#sops -c sops -d secrets/weave-os.env | grep ROUTER_ADMIN_PASSWORD
```

ログイン後はセッション Cookie (HttpOnly、7日) が付く。パスワードを変更したら
sops へ書き戻して `home-manager switch` + `systemctl --user restart weave-os.service`
(新しいパスワードで署名鍵が変わるため全セッションが無効化される)。

## 動作確認 (curl)

```sh
K=rk_...
# OpenAI 形式 (max_tokens は 8 以上。<=4 は probe 扱いでハードピンされる)
curl -sD- http://127.0.0.1:18080/v1/chat/completions \
  -H "Authorization: Bearer $K" -H 'content-type: application/json' \
  -d '{"model":"deepseek/deepseek-v4.1-flash","max_tokens":16,
       "messages":[{"role":"user","content":"ping"}]}'
# Anthropic 形式
curl -s http://127.0.0.1:18080/v1/messages \
  -H "x-api-key: $K" -H 'anthropic-version: 2023-06-01' \
  -H 'content-type: application/json' \
  -d '{"model":"deepseek/deepseek-v4.1-flash","max_tokens":32,
       "messages":[{"role":"user","content":"ping"}]}'
# モデル固定 (カタログ ID のみ。auto は擬似 ID なので force には使えない。
# 外すと 400)
curl -s http://127.0.0.1:18080/v1/chat/completions \
  -H "Authorization: Bearer $K" -H 'x-weave-force-model: moonshotai/kimi-k2.7' \
  -H 'content-type: application/json' \
  -d '{"model":"auto","max_tokens":16,
       "messages":[{"role":"user","content":"ping"}]}'
# スコアリングのプレビュー (要求モデルは無視される。検証には使わない)
curl -s http://127.0.0.1:18080/v1/route \
  -H "Authorization: Bearer $K" -H 'content-type: application/json' \
  -d '{"model":"deepseek/deepseek-v4.1-flash",
       "messages":[{"role":"user","content":"fix the test"}]}'
```
