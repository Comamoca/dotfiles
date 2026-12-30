# dotfiles

NixOS / home-manager で管理している個人の設定リポジトリ。`home.nix` と `config/`
の内容が、いま動いているこのマシン (x86_64、ホスト名 `comabook`) の環境になる。

このファイルには、どの作業でも必要な規則だけを書く。個別の仕組みの詳細は
下の「触る前に読む skill」にある。

## 応答と文書

- 思考は英語、ユーザーへの応答は日本語。
- ファイルに書く Markdown も日本語。`.kiro/specs/` では `spec.json` の
  `language` に従う。
- 頼まれた範囲は最後まで自分で進める。質問するのは、必要な情報が無いか、
  指示が決定的に曖昧なときだけにする。

## 環境

- デスクトップは [niri](https://github.com/YaLTeR/niri) (Wayland)。既定の
  セッション。
- 2 つ目のセッションは [ShojiWM](https://github.com/bea4dev/ShojiWM)。SDDM では
  「ShojiWM (systemd)」を選ぶ。シェルはどちらも DMS (DankMaterialShell)。
- Hyprland と Sway は廃止済み。設定ファイルは削除してあり、どちらも有効では
  ない。戻さない。使える前提にもしない。

## コマンド

```sh
nix fmt                                                # 整形 (treefmt)
.agents/skills/verify-dotfiles/scripts/hmcheck build   # 評価とビルド (反映しない)
.agents/skills/verify-dotfiles/scripts/hmcheck fresh   # ビルド結果が稼働中と同じか
home-manager switch --flake .#Home --impure            # home.nix 側を反映
sudo nixos-rebuild switch --flake .#NixOS              # configuration.nix 側を反映
```

- 新しいファイルは `git add` するまで flake から見えない。
- 作業ツリーには他のセッションやユーザーの未コミットの変更が残っていることが多い。
  `switch` はそれも一緒に反映するので、先に `git diff` で中身を確かめる。
  コミットには自分の変更だけを入れる。
- 検証の手順は `verify-dotfiles` skill に従う。

## 反映のしかた

| 編集する場所                         | 反映                                                |
| ------------------------------------ | --------------------------------------------------- |
| `config/` の多く                     | `$HOME` からの out-of-store symlink。編集だけで届く |
| `home.nix`、`*.nix` のモジュール     | `home-manager switch`                               |
| `configuration.nix`、`shojiwm.nix`   | `nixos-rebuild switch`                              |
| `skills/local/`、`skills/remote.nix` | `home-manager switch` (ストアへのコピー)            |
| `emacs.d/`                           | `emacsclient -s coding` で読み込む                  |

`config/` の symlink の一覧は `home.nix` の `home.file` にある。

## してはいけないこと

- **Emacs の `main` デーモンで評価しない。** ユーザーが使っているセッションで
  ある。評価は必ず `emacsclient -s coding -e '...'` で行い、単体の `emacs` も
  起動しない。適用と確認まで自分で済ませる。
- **`systemctl --user start|restart emacs@main` を実行も提案もしない。**
  ソケットを 奪い合って再起動が止まらなくなる。main のユニットは
  `emacs-main.service`。
- **`shoji_wm` を素で起動しない。** `--help` でもコンポジタが立ち上がる。
  試すときは `dotfiles-shojiwm` skill の入れ子の手順を使う。
- **DMS の include バナーで「fix」を押さない。** `config/niri/config.kdl`
  の末尾に 行が足され、設定が黙って上書きされる。`config/niri/dms/*.kdl` は DMS
  が 生成するので手で編集しない。`config.kdl` 末尾の include も消さない。
- **OmniRoute のモデル一覧を手で編集しない。** opencode / vix / droid / jcode の
  一覧は `omniroute-combos` が生成する。
- **Firefox の実プロファイルの `prefs.js` / `user.js` を触らない。** 変更は
  `configuration.nix` の enterprise policy で行う。
- **パスワードを取得、保存、パイプしない。** `NOPASSWD` の追加もしない
  (「sudo」を参照)。

## 触る前に読む skill

| 対象                                                       | skill                      |
| ---------------------------------------------------------- | -------------------------- |
| niri、DMS、`config/niri/`                                  | `dotfiles-niri-dms`        |
| ShojiWM、`config/shojiwm/`、`shojiwm.nix`、`pkgs/shojiwm/` | `dotfiles-shojiwm`         |
| oh-my-openagent、dsh の権限、OmniRoute のモデル一覧        | `dotfiles-agent-clients`   |
| Paseo、`paseo.nix`、`jcode-paseo*`                         | `dotfiles-paseo`           |
| Firefox の enterprise policy                               | `dotfiles-firefox-policy`  |
| Emacs、`emacs.d/`、`emacs.nix`                             | `emacsclient-driven-elisp` |
| `/kiro:*` と `.kiro/specs/` (仕様駆動開発)                 | `dotfiles-kiro-sdd`        |
| 変更が実機に届いたかの検証                                 | `verify-dotfiles`          |
| リポジトリの org ノート                                    | `org-project`              |

- `dotfiles-*` と `org-project` の実体は `skills/local/<name>/SKILL.md`。
  agent-skills-nix が各エージェントへ配布する。残りはこのリポジトリの
  `.agents/skills/` にある。
- skill を読み込めないエージェントは、上の実体を直接読む。
- 新しく分かったことは、まず該当する skill に書く。このファイルに足すのは、
  どの作業でも必要な規則だけにし、200 行を超えないようにする。

## グローバル指示に対するこのリポジトリの例外

- **`wt` の作業ツリー**: `$HOME` の symlink は `main` のチェックアウト
  (`~/.ghq/github.com/Comamoca/dotfiles`) を指すので、別の作業ツリーでの編集は
  実機に届かない。`main` に取り込んでから確認する。実機で見ながら調整する
  `config/` の設定は、`main` のチェックアウトで直接編集してよい。
- **TDD、ミューテーションテスト、PBT、`takt -w review`**: 振る舞いをテストできる
  コード (`bin/scripts/`、TypeScript、Emacs Lisp など) に適用する。宣言的な設定
  (Nix、KDL、JSON) と文書には求めない。代わりに `hmcheck` と実機での確認を行う。

## sudo

- `SUDO_ASKPASS` は `home.nix` (`home.sessionVariables` と
  `systemd.user.sessionVariables`) で `ksshaskpass` に設定してある。特権が必要な
  コマンドは、GUI のダイアログでユーザーにパスワードを尋ねる。
- エージェントのシェルには普通 TTY が無いので、`sudo <cmd>` だけでダイアログが
  出る。TTY があるときに強制するには `sudo -A <cmd>` を使う。
