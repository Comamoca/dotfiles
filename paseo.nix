{
  config,
  lib,
  pkgs,
  ...
}:
# Paseo (https://github.com/getpaseo/paseo) を systemd user service で常駐させる。
#
# - 実体: pkgs.paseo (flake.nix の nixpkgs-paseo input, v0.22.4。ビルド済み
#   バイナリを cache.nixos.org から取る)。`paseo` (CLI) と `paseo-server`
#   (supervisor + デーモン) の 2 本を提供する。
# - 待ち受け: 127.0.0.1:16119
#   dsh-web の 14198 と同じ命名則 (1xxxx の 4 桁にアプリ名のアルファベット
#   順位を埋める)。PASEO の P=16, A=1, S=19 を並べた 16119。一般的な Web
#   開発ポート (3000 / 4200 / 5173 / 8000 / 8080 …) や 10000 未満の帯域とは
#   重ならない。上流の既定は 6767 なので、ユニット定義で PASEO_LISTEN を
#   必ず渡す (環境変数は config.json より後に適用されるので、設定ファイルが
#   既定値のままでも待ち受けは 16119 になる)。
# - 起動: Install.WantedBy = [ "default.target" ]。このマシンは Linger=yes なので
#   ログインしていなくても PC 起動時に上がる。`X-SwitchMethod = "keep-old"` で
#   home-manager switch しても稼働中のデーモンは落ちない (定義の変更は手動
#   restart で反映)。
# - 状態: ~/.paseo (PASEO_HOME)。config.json / daemon.log / worktrees / エージェント
#   の状態が入る。config.json は Paseo 自身も書き換える (設定 UI や
#   `paseo daemon config set`) のでストアへの symlink にせず、activation で
#   「無いときだけ」実体ファイルとして置く。既存のファイルは触らない。
# - Web UI: features.webUi.enabled = true でバンドル済みのブラウザクライアントを
#   同じ 16119 番で配る (http://127.0.0.1:16119/)。待ち受けは 127.0.0.1 のまま
#   で、外部には https://paseo.comamoca.dev として Cloudflare Tunnel
#   (home.nix の cloudflared-paseo.service) と Access アプリ paseo を通して出す。
# - relay / 音声: 初回の config.json で明示的に false にする。config.json が
#   既にあって項目が無いと、Paseo は旧バージョンからの引き継ぎとみなして
#   relay (relay.paseo.sh への常時接続) を有効にし、音声モデルも自動で
#   ダウンロードする (0.22.4 で実測)。スマホ等から繋ぐときは
#   `paseo daemon config set daemon.relay.enabled true` で有効にする。
# - 起動直後: 同梱プラグインを順に読み込み終えるまで /ws は 503 を返し、CLI も
#   繋がらない (実測で毎回 2 分 20 秒前後)。Web UI の HTML は先に 200 を返す。
# - エージェント: デーモンが起動するエージェントは systemd のユニット環境を
#   引き継ぐ。claude / codex / opencode / dsh などはプロファイル側の PATH に
#   あるので PATH を明示的に渡す。
# - CLI: 既定の接続先は 127.0.0.1:6767 なので、PASEO_HOST を 16119 に向けて
#   おく (home.sessionVariables)。systemd のサービス環境には継承されないため、
#   ユニットの Environment にも同じ値を入れる (デーモンが起動するエージェントの
#   `paseo` コマンドが自分のデーモンに繋がるように)。
# - jcode: 上流に組み込みが無いので ACP のカスタムプロバイダーとして登録する
#   (agents.providers.jcode)。`jcode acp` は jcode サーバーに繋ぐだけで、
#   `acp` に付けた --provider / --model は効かない。普段の TUI が使う共有サーバー
#   (jcode.sock) に繋ぐと、新しいセッションの既定が共有サーバー側の
#   プロバイダーになり、Claude のモデルを選んでも OpenRouter 互換側に送られて
#   失敗した (2026-12-26 実測)。そのため Claude を既定にした専用サーバー
#   jcode-paseo.service を別ソケットで常駐させ、そこへ繋ぐ。
# - jcode-tui: TUI で作った既存のセッションを開くためのプロバイダー。TUI の共有
#   サーバーに繋ぐ (専用サーバーで開くと、TUI と二重書き込みになって発言が
#   消える)。`jcode acp` を直接使うと Paseo の一覧表示が TUI の応答を中断する
#   ので、中継の bin/scripts/jcode-acp-shared を挟む。詳細は docs/paseo.md。
let
  home = config.home.homeDirectory;

  # ポート番号はここだけに書く。
  port = 16119;

  dataDir = "${home}/.paseo";

  # サーバーと `jcode acp` は同じバイナリにする。~/.local/bin/jcode は開発ビルドで
  # 頻繁に差し替わるので、jcode 自身が管理する stable を使う。
  jcodeBin = "${home}/.jcode/builds/stable/jcode";
  jcodeModel = "claude-opus-5-6";
  # Claude の 5 時間枠が尽きている間の逃げ道。jcode は `--model` だけで
  # プロバイダーを跨げない (auto 解決で OpenRouter に化ける) ので、
  # Fireworks 用はプロバイダーを固定したサーバーを別ソケットで持つ。
  jcodeFireworksModel = "accounts/fireworks/models/qwen4-max";
  # Paseo の config.json は変数を展開しないので絶対パスで書く (uid 1000 固定)。
  jcodeSocket = "/run/user/1000/jcode-paseo.sock";
  jcodeFireworksSocket = "/run/user/1000/jcode-paseo-fw.sock";
  jcodeSharedSocket = "/run/user/1000/jcode.sock";

  # 既存セッションの一覧 (ACP の session/list) は stable の 1.11.7 にも上流の
  # 1.12.0 にも無く、手元のビルドにだけある。jcode-tui だけ current を使う。
  jcodeCurrentBin = "${home}/.jcode/builds/current/jcode";
  jcodeAcpShared = "${home}/.ghq/github.com/Comamoca/dotfiles/bin/scripts/jcode-acp-shared/jcode-acp-shared.mjs";

  # 初回だけ置く config.json。既存ファイルは Paseo 側の変更を残すため触らない。
  # 既存環境へのプロバイダー追加は docs/paseo.md の手順で行う。
  defaultConfig = (pkgs.formats.json { }).generate "paseo-config.json" {
    "$schema" = "https://paseo.sh/schemas/paseo.config.v1.json";
    version = 1;
    daemon = {
      listen = "127.0.0.1:${toString port}";
      relay.enabled = false;
      # 起動メニュー (What to launch) の端末プロファイル。書くと上流の既定の
      # 4 件が置き換わるので、それも並べる。jcode の TUI は起動時にプロンプトを
      # 受け取れないので、{{{prompt}}} は付けない。
      terminalProfiles = [
        {
          id = "jcode";
          name = "Jcode";
          command = "jcode";
        }
        {
          id = "claude";
          name = "Claude Code";
          command = "claude";
          args = [ "{{{prompt}}}" ];
          icon = "claude";
        }
        {
          id = "codex";
          name = "Codex";
          command = "codex";
          args = [ "{{{prompt}}}" ];
          icon = "codex";
        }
        {
          id = "opencode";
          name = "OpenCode";
          command = "opencode";
          args = [ "--prompt={{{prompt}}}" ];
          icon = "opencode";
        }
        {
          id = "pi";
          name = "Pi";
          command = "pi";
          args = [ "{{{prompt}}}" ];
          icon = "pi";
        }
      ];
    };
    features = {
      webUi.enabled = true;
      dictation.enabled = false;
      voiceMode.enabled = false;
    };
    agents.providers.jcode = {
      extends = "acp";
      label = "Jcode";
      description = "Jcode (ACP)";
      command = [
        jcodeBin
        "--socket"
        jcodeSocket
        "acp"
      ];
      additionalModels = [
        {
          id = jcodeModel;
          label = "Claude Opus 5.6";
          isDefault = true;
        }
      ];
    };
    agents.providers.jcode-fireworks = {
      extends = "acp";
      label = "Jcode (Fireworks)";
      description = "Jcode (ACP, Fireworks)";
      command = [
        jcodeBin
        "--socket"
        jcodeFireworksSocket
        "acp"
      ];
      additionalModels = [
        {
          id = jcodeFireworksModel;
          label = "Fireworks qwen4-max";
          isDefault = true;
        }
      ];
    };
    # モデルは各セッションが保存しているものを使うので、ここでは指定しない。
    agents.providers.jcode-tui = {
      extends = "acp";
      label = "Jcode (TUI)";
      description = "TUI で作った Jcode セッションの続き";
      command = [
        jcodeAcpShared
        jcodeCurrentBin
        jcodeSharedSocket
      ];
    };
  };
in
{
  home.packages = [ pkgs.paseo ];

  home.sessionVariables = {
    PASEO_HOST = "127.0.0.1:${toString port}";
  };

  home.activation.paseoConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -f "${dataDir}/config.json" ]; then
      $DRY_RUN_CMD mkdir -p "${dataDir}"
      $DRY_RUN_CMD install -m 0600 ${defaultConfig} "${dataDir}/config.json"
    fi
  '';

  # Paseo 専用の jcode サーバー。普段の TUI の共有サーバーとは別プロセス。
  #
  # 5 分クライアントが無いと jcode サーバーは idle 終了する (exit 44、固定値)。
  # 実行中のエージェントは acp 接続を保つので落ちない。Restart=always で
  # すぐ戻す。ソケットが無い瞬間に acp が起動された場合は acp 側が同じ
  # ソケットにサーバーを生やすので、待たされはしない。
  systemd.user.services.jcode-paseo = {
    Unit = {
      Description = "Jcode server for Paseo (${jcodeSocket})";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      # switch で実行中のエージェントを落とさない。
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "simple";
      ExecStart = "${jcodeBin} --socket ${jcodeSocket} --no-update --provider claude --model ${jcodeModel} serve --server-name paseo";
      WorkingDirectory = home;
      Environment = [
        "PATH=${home}/.bin:${home}/.local/bin:${config.home.profileDirectory}/bin:/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
      Restart = "always";
      RestartSec = 5;
      LimitNOFILE = 65536;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Fireworks 固定の jcode サーバー。Claude の枠が尽きたとき用。
  systemd.user.services.jcode-paseo-fireworks = {
    Unit = {
      Description = "Jcode server for Paseo, Fireworks (${jcodeFireworksSocket})";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      # switch で実行中のエージェントを落とさない。
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "simple";
      ExecStart = "${jcodeBin} --socket ${jcodeFireworksSocket} --no-update --provider fireworks --model ${jcodeFireworksModel} serve --server-name paseo-fireworks";
      WorkingDirectory = home;
      Environment = [
        "PATH=${home}/.bin:${home}/.local/bin:${config.home.profileDirectory}/bin:/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
      Restart = "always";
      RestartSec = 5;
      LimitNOFILE = 65536;
    };
    Install.WantedBy = [ "default.target" ];
  };

  systemd.user.services.paseo = {
    Unit = {
      Description = "Paseo daemon (127.0.0.1:${toString port})";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      # switch で稼働中のデーモン (と実行中のエージェント) を落とさない。
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.paseo}/bin/paseo-server";
      WorkingDirectory = home;
      Environment = [
        "PASEO_HOME=${dataDir}"
        "PASEO_LISTEN=127.0.0.1:${toString port}"
        "PASEO_WEB_UI_ENABLED=1"
        # Host / Origin の検査で許可する公開ホスト名。無いとトンネル越しは 403。
        "PASEO_HOSTNAMES=paseo.comamoca.dev"
        "PASEO_HOST=127.0.0.1:${toString port}"
        # エージェントはこの PATH で CLI を解決する (pi は ~/.bin にある)。
        "PATH=${home}/.bin:${home}/.local/bin:${config.home.profileDirectory}/bin:/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
      Restart = "on-failure";
      RestartSec = 5;
      # エージェント / ターミナルが多くの fd を使うので上限を緩める。
      LimitNOFILE = 65536;
      UMask = "0077";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
