{ pkgs }:
let
  leaf = import ../pkgs/leaf { inherit pkgs; };

  # TUI 起動の高速化を当てた作業ツリーの bin/takt を使う (経緯:
  # https://gist.github.com/Comamoca/40d6544c38eda962a99b0cd26c045a96)。
  # dist は作業ツリーで npm run build したものを読むので、ソースを変えたら
  # ビルドし直す。upstream に入ったら pkgs.takt (flake input の takt) に戻す。
  # npm は `takt install` が使うので PATH の最後に足す (上流パッケージと同じ)。
  taktWorktree = pkgs.writeShellScriptBin "takt" ''
    export PATH="$PATH:${pkgs.nodejs_24}/bin"
    exec ${pkgs.nodejs_24}/bin/node /home/coma/.ghq/github.com/Comamoca/takt.feat-optimize-startup-speed/bin/takt "$@"
  '';

  # python3.14-posthog 7.71.0 は mcp >= 2 で meta.broken = true かつテストも
  # 1 件落ちてビルドできない状態。aider-chat は posthog を直接 import しない
  # (analytics 送信のみ) ため、依存リストから外してビルドを通す。
  # - posthog を dependencies と propagatedBuildInputs の両方から除去する
  #   (片方だけだと propagatedBuildInputs 経由でビルドが走る)
  # - wheel の METADATA (requires-dist) は sdist 由来で posthog/mixpanel が残るため
  #   pythonRuntimeDepsCheckHook が "not installed" で落ちる。これを無効化する。
  aiderChatNoPosthog =
    let
      dropPosthog =
        deps:
        builtins.filter (
          d:
          !(builtins.elem (d.pname or d.name or "") [
            "posthog"
            "mixpanel"
          ])
        ) deps;
    in
    pkgs.aider-chat.overridePythonAttrs (old: {
      dependencies = dropPosthog (old.dependencies or [ ]);
      propagatedBuildInputs = dropPosthog (old.propagatedBuildInputs or [ ]);
      doCheck = false;
      # wheel の METADATA (requires-dist) は sdist 由来で posthog / mixpanel を
      # 含むため、依存から外すと pythonRuntimeDepsCheckHook が
      # "<pkg> not installed" で失敗する。フック自体は pythonRuntimeDepsCheck
      # ではなく dontCheckRuntimeDeps で無効化される。
      dontCheckRuntimeDeps = true;
    });

in
with pkgs;
[
  yazi
  # Terminal emulators
  wezterm
  alacritty
  kitty

  # Shell tools
  starship
  just
  zellij
  tmux
  herdr
  herdr-transcripts
  herdr-core
  herdr-app
  leaf

  # File managers
  felix-fm
  ranger
  thunar
  ghostty

  aiderChatNoPosthog
  claude-agent-acp

  llm-agents.claude-code
  llm-agents.opencode
  llm-agents.oh-my-opencode
  # OmO Native (`omo` コマンド)。opencode 2 では oh-my-openagent プラグインの
  # agents / tools / hooks が動かない ("OpenCode 2 support is limited") ため、
  # omo はプラグインではなく単体ハーネスとして使う。
  llm-agents.omo-ai
  llm-agents.gemini-cli
  llm-agents.crush
  llm-agents.bernstein
  llm-agents.agent-browser
  llm-agents.fence
  llm-agents.jcode
  llm-agents.dsh
  llm-agents.droid
  llm-agents.maki
  llm-agents.hax
  # vix と vixd (デーモン) の両バイナリを含む。デーモンは home.nix の
  # systemd.user.services.vixd で常駐させる。
  llm-agents.vix
  # llm-agents.codex は programs.codex.package (home.nix) 経由で入る

  gws
  google-cloud-sdk

  (import ../pkgs/terminal-browser { inherit pkgs; })

  taktWorktree
  hunk
  forgejo-cli
  git-town
]
