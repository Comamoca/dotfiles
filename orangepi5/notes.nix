{ lib, pkgs, ... }:

# glanty の作業ディレクトリを https://artifacts.comamoca.dev/glanty/ で見られるようにする。
#
# - 作業ディレクトリ直下の *.html (archify の図など、PC から送ったもの) はそのままコピー。
#   poc/ などの下の HTML は検証用なので出さない。
# - notes/ 以下の md / org は pandoc で HTML にする (スマホ幅・ダーク対応の自前テンプレート)。
# - 出力先 /var/lib/artifacts/glanty は artifacts.nix の static-web-server がそのまま配る
#   (Cloudflare Access 付き)。artifact-publish は slug "glanty" を予約語として拒否する。
# - ソースが書き換わると notes-render.path が即時に走らせる。サブディレクトリ
#   (notes/解決済み など) の変更は inotify が届かないので、timer の 5 分おきで拾う。
# - 処理は差分だけ (68 本の全変換で約 15 秒、差分なしで約 1 秒、x86_64 で実測)。
#   テンプレートかスクリプトが変わった deploy の後は全件を変換し直す。
let
  user = "coma";
  workspace = "/home/${user}/.local/share/glanty";
  notesDir = "${workspace}/notes";
  out = "/var/lib/artifacts/glanty";

  share = builtins.path {
    name = "notes-render-share";
    path = ./notes-render;
    filter = path: _: !(lib.hasSuffix ".sh" path);
  };

  render = pkgs.writeShellApplication {
    name = "notes-render";
    runtimeInputs = with pkgs; [
      pandoc
      coreutils
      findutils
      gnugrep
      gnused
      diffutils
    ];
    text = builtins.readFile ./notes-render/notes-render.sh;
  };
in
{
  systemd.tmpfiles.rules = [
    "d ${out} 0755 ${user} users -"
  ];

  systemd.services.notes-render = {
    description = "Render glanty notes and HTML for artifacts.comamoca.dev/glanty";
    environment = {
      GLANTY_HTML_DIR = workspace;
      GLANTY_NOTES_DIR = notesDir;
      GLANTY_OUT = out;
      NOTES_SHARE = "${share}";
      TZ = "Asia/Tokyo";
      LANG = "C.UTF-8";
    };
    serviceConfig = {
      Type = "oneshot";
      User = user;
      Group = "users";
      ExecStart = lib.getExe render;
      Nice = 10;
      MemoryMax = "512M";
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      ReadWritePaths = [ out ];
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };

  systemd.paths.notes-render = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = [
      workspace
      notesDir
    ];
  };

  systemd.timers.notes-render = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
    };
  };
}
