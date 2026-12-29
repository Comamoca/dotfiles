{
  config,
  pkgs,
  ...
}:
# 週 1 回、flake input を更新して NixOS / home-manager をビルドし、結果を
# comamoca.cachix.org に push する。詳細は bin/scripts/flake-weekly/flake-weekly の
# 先頭と docs/flake-weekly.md。
let
  homeDirectory = config.home.homeDirectory;

  flake-weekly = pkgs.writeShellApplication {
    name = "flake-weekly";
    runtimeInputs = with pkgs; [
      cachix
      coreutils
      diffutils
      findutils
      gawk
      git
      gnused
      jq
      nix
      openssh # openclaw-workspace (git+ssh) の更新
      util-linux
    ];
    text = builtins.readFile ./bin/scripts/flake-weekly/flake-weekly;
  };
in
{
  home.packages = [ flake-weekly ];

  systemd.user.services.flake-weekly = {
    Unit = {
      Description = "Update flake inputs, build NixOS and home-manager, push to Cachix";
      OnFailure = [ "flake-weekly-failed.service" ];
      # ビルド中の home-manager switch で止めない。
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "FLAKE_WEEKLY_REPO=${homeDirectory}/.ghq/github.com/Comamoca/dotfiles"
        # 無人で走るので、取得に認証を求めるリポジトリがあってもダイアログを出さない。
        # nix はその input を今の版のままにして続行する。
        "GIT_TERMINAL_PROMPT=0"
        "GIT_ASKPASS=${pkgs.coreutils}/bin/false"
        "SSH_ASKPASS_REQUIRE=never"
      ];
      ExecStart = "${flake-weekly}/bin/flake-weekly";
      # 通常は数時間で終わる。nixbuild.net との接続が無応答のまま残ると nix build は
      # 自分では終わらないので (2026-12-30 実測)、上限を設けて失敗として通知する。
      TimeoutStartSec = "12h";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.services.flake-weekly-failed = {
    Unit.Description = "Notify that flake-weekly failed";
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.libnotify}/bin/notify-send -u critical flake-weekly \"失敗しました。journalctl --user -u flake-weekly で確認してください\"";
    };
  };

  systemd.user.timers.flake-weekly = {
    Unit.Description = "Weekly flake update, build and Cachix push";
    Timer = {
      OnCalendar = "Sat 04:00";
      # 電源が切れていたら次の起動後に実行する。
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
