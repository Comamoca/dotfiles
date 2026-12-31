{ pkgs }:
let
  opensrc = import ../pkgs/opensrc { inherit pkgs; };
  vite-plus = import ../pkgs/vite-plus { inherit pkgs; };
  efm-langserver = import ../pkgs/efm-langserver { inherit pkgs; };
  efm-license-lint = import ../pkgs/efm-license-lint { inherit pkgs; };
  ort = import ../pkgs/ort { inherit pkgs; };
  secretlint = import ../pkgs/secretlint { inherit pkgs; };
in
with pkgs;
[
  # Development tools
  gleam.bin.latest
  deno."2.5.4"
  nodejs_24
  bun
  uv
  vite-plus
  # goda.vim (goda-pm / goda-fi) が Neovim 内から go build する
  go

  # Languages
  vlang
  clojure
  babashka
  ruby
  # Common Lisp
  # sbcl'
  # roswell
  # sbclPackages.qlot-cli

  typescript
  typescript-language-server
  efm-langserver
  luau

  # Rust build cache (RUSTC_WRAPPER は home.nix、daemon は systemd.user.services.kache)
  kache

  # Debug Adapter Protocol
  (pkgs.lib.hiPrio elixir-ls)
  lldb
  vscode-extensions.vadimcn.vscode-lldb # codelldb for Rust debugging

  opensrc

  # secretlint: 認証情報のコミット防止リンター (公式リリースバイナリを nvfetcher で取得)
  secretlint

  # kakehashi: Tree-sitterハイライトと埋め込みコードへのLSPブリッジ
  # (ランタイムでのTree-sitterパーサーコンパイルにCコンパイラが必要)
  kakehashi
  gcc
  ort
  efm-license-lint
  docker-sbx

  # sprout: ブランチごとに独立した NixOS microVM を起動する (要 /dev/kvm)
  sprout
]
