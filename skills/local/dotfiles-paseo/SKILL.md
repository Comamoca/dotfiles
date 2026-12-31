---
name: dotfiles-paseo
description: Comamoca/dotfiles の Paseo 常駐デーモン (paseo.nix、paseo.service、ポート 16119、~/.paseo/config.json) と、Paseo から使う jcode サーバー (jcode-paseo、jcode-paseo-fireworks) を触る前や、つながらない・429・401 で失敗するときに読む。
---

# Paseo 常駐デーモン

- `paseo.nix`(`home.nix` から import) が systemd user unit `paseo.service` で
  Paseo (https://github.com/getpaseo/paseo) のデーモンを常駐させる。
  `Install.WantedBy = [ "default.target" ]` + このマシンの `Linger=yes` で PC
  起動時に上がる。`X-SwitchMethod = "keep-old"` なので switch では落ちない。
- 待ち受けは `127.0.0.1:16119`(dsh-web 14198 と同じ命名則、PASEO → P=16, A=1,
  S=19)。上流の既定は 6767 なので、ユニットの `PASEO_LISTEN` で必ず 16119
  を渡す。CLI は `PASEO_HOST=127.0.0.1:16119`(home.sessionVariables)
  でそのデーモンに繋がる。
- パッケージは flake input `nixpkgs-paseo`(rev 固定の nixpkgs) の 0.22.4。
  `follows` で本体の nixpkgs に揃えない (cache.nixos.org のビルド済みバイナリが
  使えなくなり、長いソースビルドになる)。更新は `flake.nix` の rev
  を書き換える。
- `~/.paseo/config.json` は Paseo 自身も書き換えるので、ストアへの symlink に
  しない。activation はファイルが無いときだけ実体として置く。待ち受けと Web UI
  の有効化はユニットの環境変数 (`PASEO_LISTEN` / `PASEO_WEB_UI_ENABLED`) でも
  渡してあるので、設定ファイルが既定値のままでも 16119 で上がる。
- 外部公開は
  `https://paseo.comamoca.dev`。`cloudflared-paseo.service`(`home.nix`) と
  Cloudflare Access のアプリ `paseo` を通る。`paseo.service` の
  `PASEO_HOSTNAMES` に公開ホスト名が無いと 403 になる。
- Paseo からの jcode は ACP のカスタムプロバイダー。新規セッション用は 2 つ。
  `jcode` → `jcode-paseo.service`(`/run/user/1000/jcode-paseo.sock`、Claude
  既定、 `claude-opus-5-6`)、`jcode-fireworks` → `jcode-paseo-fireworks.service`
  (`/run/user/1000/jcode-paseo-fw.sock`、`--provider fireworks`、
  `accounts/fireworks/models/qwen4-max`)。TUI の共有サーバー (`jcode.sock`) に
  向けると別プロバイダーに送られて失敗する。
- TUI で作った既存セッションは `jcode-tui` で開く (Web UI の「セッションを
  インポート」か `paseo import <id> --provider jcode-tui --cwd <path>`)。共有
  サーバーに `bin/scripts/jcode-acp-shared` を挟んで繋ぐ。**`jcode` /
  `jcode-fireworks` で import しない**: TUI
  と別サーバーになり、発言がエラー無しで 消える (実測)。中継を外して `jcode acp`
  を直接繋ぐのも不可: Paseo の一覧表示が TUI の応答を中断する (実測)。一覧に要る
  `session/list` は `~/.jcode/builds/current` にだけあり、stable の 1.11.7
  と上流の 1.12.0 には無い。
- `jcode acp` は `--provider` / `--model` を無視するので、Paseo 側でモデルを
  変えてもプロバイダーは跨げない。Claude の 5 時間枠が尽きると 「No
  tokens/providers left … 429」で死ぬため、Fireworks 固定のサーバーを
  別ソケットに立てて逃げ道にしてある。jcode のモデル名単体は `auto` 解決で
  OpenRouter に化ける (`accounts/fireworks/models/...` でも 401)。
- jcode サーバーはクライアント 0 のまま 5 分で idle 終了する (exit 44、
  `IDLE_TIMEOUT_SECS` は固定)。`--debug-socket` でも止まらない。ユニットは
  `Restart=always` なので `NRestarts` が 12/時ずつ増えるが異常ではない。
  ソケットが無い瞬間は `jcode acp` が自分でサーバーを生やす。
- 詳細は `docs/paseo.md`。
