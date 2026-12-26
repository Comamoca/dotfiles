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
#   なので、外部公開するなら dsh-web / omnigent と同じく Cloudflare Tunnel を
#   足すこと (未設定)。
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
let
  home = config.home.homeDirectory;

  # ポート番号はここだけに書く。
  port = 16119;

  dataDir = "${home}/.paseo";

  # 初回だけ置く config.json。既存ファイルは Paseo 側の変更を残すため触らない。
  defaultConfig = (pkgs.formats.json { }).generate "paseo-config.json" {
    "$schema" = "https://paseo.sh/schemas/paseo.config.v1.json";
    version = 1;
    daemon = {
      listen = "127.0.0.1:${toString port}";
      relay.enabled = false;
    };
    features = {
      webUi.enabled = true;
      dictation.enabled = false;
      voiceMode.enabled = false;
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
