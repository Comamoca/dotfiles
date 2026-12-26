# Paseo の常駐構成

Paseo (<https://github.com/getpaseo/paseo>) は Claude Code / Codex / OpenCode /
dsh などのコーディングエージェントを 1 つのデーモンで束ね、デスクトップ /
モバイル / Web / CLI から操作するための環境である。このリポジトリでは nixpkgs の
ビルド済みパッケージを使い、systemd user unit として常駐させる。

- パッケージ: `pkgs.paseo` 0.22.4(flake input `nixpkgs-paseo`)。本体の nixpkgs の
  paseo は 0.14.0 と古いため、rev を paseo 専用に固定している。更新は `flake.nix`
  の rev を書き換える
- home-manager モジュール: `paseo.nix`(`home.nix` から import)
- flake の overlay: `flake.nix` の `homeConfigHome` のモジュール

## 待ち受けポート

**16119**(`127.0.0.1` のみ)。

`dsh-web` の 14198 / `omnigent` の 14197 と同じ命名則で、1xxxx の 4 桁に
アプリ名のアルファベット順位を埋める。PASEO の P=16, A=1, S=19 を並べた
16119。一般的な Web 開発ポート (3000 / 4200 / 5173 / 8000 / 8080 …) や
10000 未満の帯域とは重ならない。

上流の既定は 6767 番なので、ユニットの `PASEO_LISTEN` で必ず 16119 を渡す。
環境変数は `config.json` より後に適用されるので、設定ファイル側が既定値の
ままでも待ち受けは 16119 になる。

## 構成要素

| 種別              | パス                        | 役割                                                     |
| ----------------- | --------------------------- | -------------------------------------------------------- |
| systemd user unit | `paseo.service`             | `paseo-server`(supervisor + デーモン)                   |
| CLI               | `~/.nix-profile/bin/paseo`  | 端末から操作する。`PASEO_HOST` で 16119 を向く           |
| 設定              | `~/.paseo/config.json`      | 待ち受け、Web UI の有効化(activation が無いときだけ置く) |
| 状態              | `~/.paseo`                  | ログ、worktree、エージェントの状態                       |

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

`features.webUi.enabled = true` で、バンドル済みのブラウザクライアントを
同じ 16119 番で配る。`http://127.0.0.1:16119/` を開く。待ち受けは
`127.0.0.1` のままなので、外部公開するなら `dsh-web` / `omnigent` と同じく
Cloudflare Tunnel (`cloudflared-paseo.service`) と Access アプリを足す。

## relay

activation が置く `config.json` で明示的に無効にしている。項目が無い
`config.json` があると、Paseo は旧バージョンからの引き継ぎとみなして relay
(`relay.paseo.sh`) を有効にする (0.22.4 で実測)。音声入力 (`features.dictation` /
`features.voiceMode`) も同様で、モデルを自動でダウンロードするため無効にしている。

スマホアプリ等から relay 経由で繋ぐときは有効にする。再起動は要らない。

```sh
paseo daemon config set daemon.relay.enabled true
```

## エージェント

デーモンが起動するエージェントは systemd のユニット環境を引き継ぐ。
claude / codex / opencode / dsh などはプロファイル側の PATH にあるので、
ユニットの `PATH` に `~/.nix-profile/bin` と `/run/current-system/sw/bin`、
`pi` などがある `~/.bin` と `~/.local/bin` を渡している。
`paseo` コマンド自身が自分のデーモンに繋がるよう、ユニットと
`home.sessionVariables` の両方に `PASEO_HOST=127.0.0.1:16119` を入れてある。

## jcode

Paseo に組み込みの jcode プロバイダーは無いので、ACP のカスタムプロバイダー
(`agents.providers.jcode`) として登録している。Paseo は `jcode acp` を起動し、
それが Paseo 専用の jcode サーバー `jcode-paseo.service`
(`/run/user/1000/jcode-paseo.sock`、既定モデル `claude-opus-5-6`) に繋がる。

普段の TUI が使う共有サーバーには繋がない。新しいセッションの既定が共有サーバー側の
プロバイダーになり、Claude のモデルを選んでも OpenRouter 互換側に送られて失敗した。
`jcode acp` に `--provider` / `--model` を付けても変わらない (2026-12-26 実測)。

activation は既存の `~/.paseo/config.json` を触らないので、既存環境には次で登録する。
`agents.providers.jcode` を直接指定すると `config set` が失敗するため、
`agents.providers` を丸ごと渡す (他のプロバイダー設定があれば一緒に書く)。

```sh
paseo daemon config set agents.providers '{"jcode":{"extends":"acp","label":"Jcode","description":"Jcode (ACP)","command":["/home/coma/.jcode/builds/stable/jcode","--socket","/run/user/1000/jcode-paseo.sock","acp"],"additionalModels":[{"id":"claude-opus-5-6","label":"Claude Opus 5.6","isDefault":true}]}}'
```

使うときは Web UI でプロバイダーに Jcode を選ぶか、CLI で次のように実行する。

```sh
paseo run --provider jcode "テストを実行して"
```

jcode を更新したら `systemctl --user restart jcode-paseo` で反映する。

## 確認

```sh
systemctl --user status paseo jcode-paseo
journalctl --user -u paseo -n 50
curl -sI http://127.0.0.1:16119/
paseo daemon status
```

起動直後は同梱プラグインの読み込みが終わるまで `/ws` が 503 を返し、`paseo` も
`Unexpected server response: 503` で失敗する (実測で毎回 2 分 20 秒前後)。Web UI の
HTML は先に 200 を返すので、準備完了は `paseo daemon status` で判断する。
