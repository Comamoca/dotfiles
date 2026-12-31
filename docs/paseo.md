# Paseo の常駐構成

Paseo (<https://github.com/getpaseo/paseo>) は Claude Code / Codex / OpenCode /
dsh などのコーディングエージェントを 1 つのデーモンで束ね、デスクトップ /
モバイル / Web / CLI から操作するための環境である。このリポジトリでは nixpkgs の
ビルド済みパッケージを使い、systemd user unit として常駐させる。

- パッケージ: `pkgs.paseo` 0.22.4(flake input `nixpkgs-paseo`)。本体の nixpkgs
  の paseo は 0.14.0 と古いため、rev を paseo 専用に固定している。更新は
  `flake.nix` の rev を書き換える
- home-manager モジュール: `paseo.nix`(`home.nix` から import)
- flake の overlay: `flake.nix` の `homeConfigHome` のモジュール

## 待ち受けポート

**16119**(`127.0.0.1` のみ)。

`dsh-web` の 14198 / `omnigent` の 14197 と同じ命名則で、1xxxx の 4 桁に
アプリ名のアルファベット順位を埋める。PASEO の P=16, A=1, S=19 を並べた
16119。一般的な Web 開発ポート (3000 / 4200 / 5173 / 8000 / 8080 …) や 10000
未満の帯域とは重ならない。

上流の既定は 6767 番なので、ユニットの `PASEO_LISTEN` で必ず 16119 を渡す。
環境変数は `config.json` より後に適用されるので、設定ファイル側が既定値の
ままでも待ち受けは 16119 になる。

## 構成要素

| 種別              | パス                       | 役割                                                     |
| ----------------- | -------------------------- | -------------------------------------------------------- |
| systemd user unit | `paseo.service`            | `paseo-server`(supervisor + デーモン)                    |
| CLI               | `~/.nix-profile/bin/paseo` | 端末から操作する。`PASEO_HOST` で 16119 を向く           |
| 設定              | `~/.paseo/config.json`     | 待ち受け、Web UI の有効化(activation が無いときだけ置く) |
| 状態              | `~/.paseo`                 | ログ、worktree、エージェントの状態                       |

`paseo.service` は `Install.WantedBy = [ "default.target" ]` で宣言している。
このマシンは `Linger=yes` なので、ログインしていなくても PC 起動時に上がる。
`X-SwitchMethod = "keep-old"` なので `home-manager switch` しても稼働中の
デーモン (と実行中のエージェント) は落ちない。定義の変更は
`systemctl --user restart paseo` で反映する。

`~/.paseo/config.json` は Paseo 自身も書き換える (設定 UI や
`paseo daemon config set`) ので、ストアへの symlink にしない。activation は
ファイルが無いときだけ実体として作る (`install -m 0600`)。既存のファイルは
触らないので、`paseo daemon config set` の変更は switch をまたいで残る。

## Web UI

`features.webUi.enabled = true` で、バンドル済みのブラウザクライアントを同じ
16119 番で配る。手元では `http://127.0.0.1:16119/`、外からは
`https://paseo.comamoca.dev/` を開く。

待ち受けは `127.0.0.1` のままで、外部からの経路は Cloudflare Tunnel だけ。

- トンネル: `cloudflared-paseo.service`(`home.nix`)。トークンは sops の
  `paseo-cloudflared-token`。ingress は Cloudflare 側の設定が正本
- 認証: Cloudflare Access のアプリ `paseo`。`opencode.comamoca.dev`
  と同じ条件で、 許可は `comamoca.dev@gmail.com`、セッションは 24 時間
- 許可ホスト: `paseo.service` の `PASEO_HOSTNAMES=paseo.comamoca.dev`。Paseo は
  Host と Origin を検査するので、無いとトンネル越しのアクセスが 403 になる

Paseo からはコマンドを実行できるエージェントを操作できる。公開をやめるときは DNS
レコードを先に消し、Access アプリはその後で消す。

## relay

activation が置く `config.json` で明示的に無効にしている。項目が無い
`config.json` があると、Paseo は旧バージョンからの引き継ぎとみなして relay
(`relay.paseo.sh`) を有効にする (0.22.4 で実測)。音声入力 (`features.dictation`
/ `features.voiceMode`)
も同様で、モデルを自動でダウンロードするため無効にしている。

スマホアプリ等から relay 経由で繋ぐときは有効にする。再起動は要らない。

```sh
paseo daemon config set daemon.relay.enabled true
```

## エージェント

デーモンが起動するエージェントは systemd のユニット環境を引き継ぐ。 claude /
codex / opencode / dsh などはプロファイル側の PATH にあるので、 ユニットの
`PATH` に `~/.nix-profile/bin` と `/run/current-system/sw/bin`、 `pi` などがある
`~/.bin` と `~/.local/bin` を渡している。 `paseo`
コマンド自身が自分のデーモンに繋がるよう、ユニットと `home.sessionVariables`
の両方に `PASEO_HOST=127.0.0.1:16119` を入れてある。

## jcode

Paseo に組み込みの jcode プロバイダーは無いので、ACP のカスタムプロバイダー
として登録している。新しいセッションには次の 2 つを使う。TUI で作った既存の
セッションを開くときは `jcode-tui` を使う (「TUI のセッションの続きを Paseo
で送る」を参照)。

| プロバイダー      | systemd unit            | ソケット                             | 既定モデル                            |
| ----------------- | ----------------------- | ------------------------------------ | ------------------------------------- |
| `jcode`           | `jcode-paseo`           | `/run/user/1000/jcode-paseo.sock`    | `claude-opus-5-6` (Claude OAuth)      |
| `jcode-fireworks` | `jcode-paseo-fireworks` | `/run/user/1000/jcode-paseo-fw.sock` | `accounts/fireworks/models/qwen4-max` |

`jcode-fireworks` は Claude の 5 時間枠が尽きている間の逃げ道。Claude が
尽きると jcode は「No tokens/providers left ... Anthropic ... 429」で失敗する
(2026-12-30 実測)。TUI なら `/model` でプロバイダーごと切り替えられるが、 Paseo
からはモデル名しか渡せない。jcode のモデル名は `auto` 解決で OpenRouter に化ける
(`-m accounts/fireworks/models/...` でも 401 になる) ので、 プロバイダーを
`--provider fireworks` で固定したサーバーを別ソケットに立て、 Paseo
側のプロバイダーも分けている。

Paseo は `jcode acp` を起動し、それがそのソケットの jcode サーバーに繋がる。
`jcode acp` に `--provider` / `--model` を付けても効かない
(サーバーの既定が使われる。 2026-12-30 実測)
ので、プロバイダーの切り替えはサーバー側の起動引数でしか できない。

普段の TUI
が使う共有サーバーには繋がない。新しいセッションの既定が共有サーバー側の
プロバイダーになり、Claude のモデルを選んでも OpenRouter
互換側に送られて失敗した。

jcode サーバーはクライアントが 0 のまま 5 分経つと idle 終了する (exit 44、
`IDLE_TIMEOUT_SECS` は固定で設定不可)。実行中のエージェントは acp 接続を保つので
落ちない。ユニットは `Restart=always` で戻すため `NRestarts` が
12/時ずつ増えるが 異常ではない。`--debug-socket` を付けても idle
終了は止まらなかった (実測)。 ソケットが無い瞬間にエージェントが始まった場合は
`jcode acp` 自身が同じソケットに サーバーを生やす (「Starting server...」)
ので待たされない。

activation は既存の `~/.paseo/config.json`
を触らないので、既存環境には次で登録する。 `agents.providers.jcode`
を直接指定すると `config set` が失敗するため、 `agents.providers` を丸ごと渡す
(他のプロバイダー設定があれば一緒に書く)。

```sh
paseo daemon config set agents.providers '{"jcode":{"extends":"acp","label":"Jcode","description":"Jcode (ACP)","command":["/home/coma/.jcode/builds/stable/jcode","--socket","/run/user/1000/jcode-paseo.sock","acp"],"additionalModels":[{"id":"claude-opus-5-6","label":"Claude Opus 5.6","isDefault":true}]},"jcode-fireworks":{"extends":"acp","label":"Jcode (Fireworks)","description":"Jcode (ACP, Fireworks)","command":["/home/coma/.jcode/builds/stable/jcode","--socket","/run/user/1000/jcode-paseo-fw.sock","acp"],"additionalModels":[{"id":"accounts/fireworks/models/qwen4-max","label":"Fireworks qwen4-max","isDefault":true}]},"jcode-tui":{"extends":"acp","label":"Jcode (TUI)","description":"TUI で作った Jcode セッションの続き","command":["/home/coma/.ghq/github.com/Comamoca/dotfiles/bin/scripts/jcode-acp-shared/jcode-acp-shared.mjs","/home/coma/.jcode/builds/current/jcode","/run/user/1000/jcode.sock"]}}'
```

使うときは Web UI でプロバイダーに Jcode / Jcode (Fireworks) を選ぶか、CLI
で次のように実行する。

```sh
paseo run --provider jcode "テストを実行して"
paseo run --provider jcode-fireworks "テストを実行して"
```

jcode を更新したら `systemctl --user restart jcode-paseo jcode-paseo-fireworks`
で反映する。

### 起動メニューから jcode の TUI を開く

新しいワークスペースの「What to launch」で Jcode を選ぶと、Paseo の端末で jcode
の TUI が開く。このメニューに並ぶのは ACP のプロバイダーではなく、
`daemon.terminalProfiles` の端末プロファイル。上流の既定は Claude Code / Codex /
OpenCode / Pi の 4 件で、設定すると置き換わるため、`paseo.nix` には既定の 4 件も
書いてある。既存環境には次で登録する (再起動は要らない)。

```sh
paseo daemon config set daemon.terminalProfiles '[{"id":"jcode","name":"Jcode","command":"jcode"},{"id":"claude","name":"Claude Code","command":"claude","args":["{{{prompt}}}"],"icon":"claude"},{"id":"codex","name":"Codex","command":"codex","args":["{{{prompt}}}"],"icon":"codex"},{"id":"opencode","name":"OpenCode","command":"opencode","args":["--prompt={{{prompt}}}"],"icon":"opencode"},{"id":"pi","name":"Pi","command":"pi","args":["{{{prompt}}}"],"icon":"pi"}]'
```

jcode の TUI は起動時にプロンプトを受け取れないので、開いてから入力する。Paseo
の チャット画面で jcode を使うときは、メニューは「Chat」のまま、モデルの選択で
Jcode を選ぶ。

### TUI のセッションの続きを Paseo で送る

プロバイダー `jcode-tui` (表示名「Jcode (TUI)」) で開く。TUI の共有サーバー
(`/run/user/1000/jcode.sock`) に繋がるので、TUI で開いたままでも履歴は 1 本に
まとまる。

- Web UI: 「セッションをインポート」を開き、Jcode (TUI) のセッションを選ぶ。
  一覧には題名だけが出る。
- CLI: セッション ID と作業ディレクトリを渡す。

  ```sh
  paseo import session_xxx --provider jcode-tui --cwd /path/to/project
  paseo send <agentId> "続きの指示"
  ```

使うときの制約は次のとおり。

- 応答中のセッションに送ると `Already processing a message` になり、その発言は
  保存されない。終わってから送り直す。
- import した後に TUI で打った発言は、Paseo の履歴には出ない。応答だけが、次に
  Paseo から送ったときに混ざることがある。
- `jcode` / `jcode-fireworks` のサーバーが開いているセッションは断られる。
  元のプロバイダーで続ける。
- 新しいセッションは `jcode` / `jcode-fireworks` で作る。`jcode-tui` で作ると
  共有サーバーの既定のプロバイダーになる。

**TUI のセッションを `jcode` や `jcode-fireworks` で import しない。** import
はできるが、TUI が同じセッションを開いていると 2 つのサーバーが別々に
保存し、片方の発言がエラー無しで消える。同じ理由で、Paseo の `jcode` で
動かしているセッションを TUI で `--resume` しない。

#### 中継を挟む理由

`jcode-tui` は `jcode acp` を直接呼ばず、`bin/scripts/jcode-acp-shared` を挟む。
どれも 2026-12-31 に使い捨てのセッションで実測した。

| `jcode acp` を直接使ったときの問題                                                                                                              | 中継の動作                                                                                            |
| ----------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Paseo の一覧は全セッションを `session/load` して `session/close` する。jcode は close で応答を中断するので、一覧を開くだけで TUI の応答が止まる | 一覧に使った接続の load を断る。Paseo は題名だけで一覧を出す                                          |
| Paseo でエージェントを閉じたときも close が送られ、TUI が始めた応答が止まる                                                                     | 自分が送った発言の応答中だけ close を渡す                                                             |
| 別のサーバーが開いているセッションも load でき、二重書き込みになる                                                                              | `~/.jcode/active_pids` の PID を見て断る                                                              |
| 履歴の再生で、ツールの出力も区切りの無い発言として届く。Paseo が前後の発言と 1 つにつなぎ、Markdown が崩れる                                    | `~/.jcode/sessions` と突き合わせ、ツールの出力はツール呼び出しに戻し、発言ごとに `messageId` を付ける |

Paseo は取り込んだ履歴を自分で保存し、`paseo agent reload`
でも作り直さない。表示が
崩れたまま取り込んだエージェントは、`paseo delete <agentId>` で消してから import
し直す。アーカイブしてからの import は同じエージェントが戻るだけで、直らない。
jcode
側のセッションは消えない。応答中に消すと応答が止まるので、終わってから行う。

一覧に要る ACP の `session/list` は、stable の v1.11.7 にも上流の v1.12.0 にも
無い。手元のビルド (`~/.jcode/builds/current`) にだけあるので、`jcode-tui` は
それを使う。`current` を `session/list` の無い版に替えると一覧は空になるが、 ID
を指定した import は使える。

`jcode` と `jcode-fireworks` は stable のままにする。`session/list` のある版に
上げると、この 2 つの一覧にも TUI のセッションが出て、二重書き込みを
起こしやすくなる。

中継のテストは次で実行する。

```sh
node --test bin/scripts/jcode-acp-shared/jcode-acp-shared.test.mjs
```

## 確認

```sh
systemctl --user status paseo jcode-paseo jcode-paseo-fireworks
journalctl --user -u paseo -n 50
curl -sI http://127.0.0.1:16119/
paseo daemon status
paseo provider ls
paseo provider models jcode
paseo provider models jcode-fireworks
```

起動直後は同梱プラグインの読み込みが終わるまで `/ws` が 503 を返し、`paseo` も
`Unexpected server response: 503` で失敗する (実測で毎回 2 分 20 秒前後)。Web UI
の HTML は先に 200 を返すので、準備完了は `paseo daemon status` で判断する。
