{
  pkgs,
  inputs,
  ...
}:

# herdr (AI エージェント向けターミナルワークスペース) のサーバーを
# Orange Pi 5 で常駐させる。
#
# - `herdr server` はフォアグラウンドで動くヘッドレスサーバー
#   (上流ドキュメントの "supervised or service-style setups" 向け)。
#   ソケットは XDG_RUNTIME_DIR ではなく ~/.config/herdr 配下に作られるので、
#   coma の user service で動かせば SSH ログインした coma の `herdr` からも
#   同じサーバーに attach できる。
# - linger (omniroute.nix でも有効) により、ログインしていなくても起動時に立ち上がる。
# - 接続はクライアント側から SSH で行う:
#     herdr --remote orangepi5          # 一時 attach
#     herdr machine add orangepi5       # サイドバーに常設
#   herdr 自体は TCP を listen しないので firewall の変更は不要。
# - サービスを stop/restart すると pane のプロセスは終わる (レイアウトは
#   次回起動時に復元される)。止めるときは `herdr server stop` でもよい。
let
  herdr = inputs.herdr.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  # `herdr --remote` は remote の PATH 上の herdr を優先して使う。
  # 無いと ~/.local/bin へのバイナリ配布を提案してくるので、system に入れておく。
  environment.systemPackages = [ herdr ];

  users.users.coma.linger = true;

  systemd.user.services.herdr = {
    description = "herdr headless server";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${herdr}/bin/herdr server";
      # `herdr server stop` は正常終了なので再起動しない。異常終了だけ拾う。
      Restart = "on-failure";
      RestartSec = 5;
      WorkingDirectory = "%h";
    };
  };
}
