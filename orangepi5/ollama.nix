{
  pkgs,
  ...
}:

# Ollama サーバー (`ollama serve`, 127.0.0.1:11434) を coma の user service で常駐させる。
#
# - pi は `ollama launch pi` が生成した ~/.pi/agent/models.json で
#   http://127.0.0.1:11434/v1 を向き、`*:cloud` モデルもローカルの ollama serve
#   経由で ollama.com に転送される。以前は手動で起動していたため、再起動で
#   サーバーが消えて pi が ECONNREFUSED になっていた。
# - nixpkgs の services.ollama を使わないのは、DynamicUser / ProtectHome=true で
#   動くため ~/.ollama (ollama.com にサインイン済みの id_ed25519) を読めないから。
#   user = "coma" にすると users.users.coma を system user として再定義してしまう。
#   coma の user service なら既存のサインインと ~/.ollama/models をそのまま使える。
# - linger (herdr.nix / omniroute.nix でも有効) により、ログインしていなくても起動時に立ち上がる。
# - listen は既定の 127.0.0.1:11434 のみ。firewall の変更は不要。
{
  # `ollama launch` / `ollama signin` などの CLI を SSH から使えるようにする。
  # CLI は OLLAMA_HOST 既定値で同じサーバーに接続する。
  environment.systemPackages = [ pkgs.ollama ];

  users.users.coma.linger = true;

  systemd.user.services.ollama = {
    description = "Ollama server";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "coma";
    serviceConfig = {
      ExecStart = "${pkgs.ollama}/bin/ollama serve";
      Restart = "on-failure";
      RestartSec = 5;
      WorkingDirectory = "%h";
    };
  };
}
