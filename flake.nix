{
  #ref: https://github.com/yasunori0418/dotfiles/blob/485eee2794c2e5217823b7bba5201e9f9fe16d1e/flake.nix#L2
  description = "My dotfiles, all my effort, my sword.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # services.ollama.package 専用。可動タグを builtins.fetchTarball + 固定
    # sha256 で取っていたため、上流が進むたび hash mismatch で評価が壊れていた。
    # flake input にして flake.lock で固定する。
    # 既存の nixpkgs とはブランチが異なる (nixpkgs-unstable vs nixos-unstable)
    # ので、統合せず別 input のままにしてある。
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    # orangepi5 の glanty 用 VM サンドボックス (orangepi5/microvm.nix)。
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    chaotic.url = "github:chaotic-cx/nyx/nyxpkgs-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    quickshell = {
      url = "git+https://git.outfoxxed.me/outfoxxed/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms = {
      url = "github:AvengeMedia/DankMaterialShell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    mozilla-overlay.url = "github:mozilla/nixpkgs-mozilla";
    catppuccin.url = "github:catppuccin/nix";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    neovim-nightly-overlay.url = "github:nix-community/neovim-nightly-overlay";
    emacs-overlay.url = "github:nix-community/emacs-overlay";
    nak.url = "github:comamoca/flake-nak";
    nur-packages.url = "github:Comamoca/nur-packages";
    eqsh = {
      url = "github:eq-desktop/eqsh";
      flake = false;
    };

    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    xremap.url = "github:xremap/nix-flake";
    sops-nix.url = "github:Mic92/sops-nix";
    ghostty = {
      url = "github:ghostty-org/ghostty";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lem.url = "github:lem-project/lem";

    nixos-wsl.url = "github:nix-community/NixOS-WSL/main";
    niri.url = "github:sodiboo/niri-flake";
    deno-overlay.url = "github:haruki7049/deno-overlay";

    nix-ld = {
      url = "github:Mic92/nix-ld";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    gleam-overlay.url = "github:Comamoca/gleam-overlay";
    # Nostr リレー。orangepi5 で relay.comamoca.dev として動かす (orangepi5/tasuki.nix)。
    # nixpkgs は合わせない: tasuki 側の flake.lock で固定した gleam2nix / bun で
    # ビルドが通ることを確認しているため。
    tasuki.url = "github:Comamoca/tasuki";
    llm-agents.url = "github:numtide/llm-agents.nix";
    # TAKT。上流の flake.nix が npmDepsHash をリリース検査で管理しているので、
    # pkgs/takt (bun install 前提で、上流に bun.lock が無くなり通らない) をやめて
    # 上流のパッケージをそのまま使う。リリースタグで固定する。
    takt = {
      url = "github:nrslib/takt/v0.80.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    go-overlay.url = "github:purpleclay/go-overlay";
    deploy-rs.url = "github:serokell/deploy-rs";
    hermes-agent.url = "github:NousResearch/hermes-agent";
    openclaw-workspace = {
      url = "git+ssh://git@github.com/Comamoca/openclaw-workspace";
      flake = false;
    };
    worktrunk.url = "github:max-sixty/worktrunk";

    # ~/.claude/skills などエージェントの skill ディレクトリを宣言的に管理する。
    # skill の実体は ./skills/ 配下に置き、home-manager モジュールから同期する。
    agent-skills = {
      url = "github:Kyure-A/agent-skills-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    codex-plugin-cc = {
      url = "github:openai/codex-plugin-cc/db52e28f4d9ded852ab3942cea316258ae4ef346";
      flake = false;
    };

    herdr = {
      url = "github:ogulcancelik/herdr";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # herdr のプラグイン (コーディングエージェントのセッション横断検索)。
    # flake ではないので flake = false でツリーだけ取得し、pkgs/herdr-transcripts
    # でパッケージ化して `herdr plugin link` する。
    herdr-transcripts = {
      url = "github:hxreborn/herdr-transcripts";
      flake = false;
    };

    hunk = {
      url = "github:modem-dev/hunk";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    weave-router = {
      url = "github:weave-os/router/router-v0.2.28";
      flake = false;
    };

    # main の vendorHash が go.mod と同期切れしている (2026-08-24 時点) ため
    # セルフコンシステントな v0.18.0 タグにピン留めする。
    hister = {
      url = "github:asciimoo/hister/v0.18.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Tree-sitterハイライトと埋め込みコードへのLSPブリッジを提供するlanguage server。
    # v1.0.0 タグにピン留めする。
    kakehashi = {
      url = "github:atusy/kakehashi/v1.0.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Git ブランチごとに独立した NixOS microVM を起動する開発環境ツール。
    # 0.x で CLI や設定が変わりうるので、リリースタグで固定する。
    sprout = {
      url = "github:natsukium/sprout/v0.2.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # TypeScript(TSX) で設定する Wayland コンポジタ。niri と並ぶ別セッションとして
    # shojiwm.nix から使う。上流は毎日のように動くので、更新は
    # `nix flake update shojiwm` で意図して行い、ShojiWM セッションで
    # 動作確認してから取り込む。NixOS モジュールはパッケージをシステムの pkgs で
    # ビルドするため、follows は lock から余分な nixpkgs を外すためだけのもの。
    shojiwm = {
      url = "github:bea4dev/ShojiWM";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Paseo (https://github.com/getpaseo/paseo)。コーディングエージェントを
    # 束ねるデーモンで、paseo.nix が systemd user unit として常駐させる。
    # 本体の nixpkgs にある paseo は 0.14.0 と古いので、0.22.4 が入った
    # nixpkgs の rev を paseo 専用に固定する。cache.nixos.org にビルド済み
    # バイナリがあるのでビルドは走らない (follows で本体の nixpkgs に
    # 揃えるとキャッシュが外れ、1 時間級のビルドになる)。
    # 更新はこの rev を書き換える。本体の nixpkgs が追いついたら消してよい。
    nixpkgs-paseo.url = "github:NixOS/nixpkgs/c6886d43ba48ee635b6fdd0959ce725b4d72efd2";
  };

  nixConfig = {
    extra-substituters = [
      "https://cache.numtide.com"
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  outputs =
    {
      self,
      nixpkgs,
      nixos-hardware,
      home-manager,
      treefmt-nix,
      chaotic,
      nix-ld,
      gleam-overlay,
      nix-index-database,
      deploy-rs,
      eqsh,
      quickshell,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      treefmtEval = treefmt-nix.lib.evalModule pkgs ./treefmt.nix;

      # Omnigent (omnigent.nix が systemd user unit で常駐させる)。依存は上流
      # v0.19.1 の uv.lock に固定してある (pkgs/omnigent)。overlay 内の
      # `prev.python314Packages` は overlays 引数の `pkgs` 由来で後続 overlay の
      # 影響を受けるため、ビルドに使うパッケージはここで完成させる。
      omnigent = pkgs.python314Packages.callPackage ./pkgs/omnigent { };

      overlays = [
        # Shadow deprecated stdenv.is{Linux,Aarch64,Darwin} with the recommended
        # hostPlatform equivalents. Several external overlays still use the old
        # names and would otherwise emit evaluation warnings.
        (final: prev: {
          stdenv = prev.stdenv // {
            isLinux = prev.stdenv.hostPlatform.isLinux;
            isAarch64 = prev.stdenv.hostPlatform.isAarch64;
            isDarwin = prev.stdenv.hostPlatform.isDarwin;
          };
        })
        inputs.neovim-nightly-overlay.overlays.default
        (import inputs.emacs-overlay)
        inputs.nak.overlays.default
        inputs.deno-overlay.overlays.deno-overlay
        inputs.mozilla-overlay.overlays.firefox
        inputs.niri.overlays.niri
        # WORKAROUND(sodiboo/niri-flake#1851): nixpkgs removed libdisplay-info_0_2
        # (2026-08-04, now a throwing alias) while niri-flake's make-niri asserts
        # version == "0.2.0". Shadow the alias with a real 0.2.0 build via the
        # generic expression still shipped in nixpkgs.
        # Remove once https://github.com/sodiboo/niri-flake/pull/1853 lands.
        (final: prev: {
          libdisplay-info_0_2 = final.callPackage (import
            "${inputs.nixpkgs}/pkgs/by-name/li/libdisplay-info/generic.nix"
            {
              version = "0.2.0";
              hash = "sha256-6xmWBrPHghjok43eIDGeshpUEQTuwWLXNHg7CnBUt3Q=";
            }
          ) { };
        })
        inputs.gleam-overlay.overlays.default
        inputs.llm-agents.overlays.shared-nixpkgs
        (final: prev: {
          takt = inputs.takt.packages.${final.stdenv.hostPlatform.system}.default;
        })
        inputs.go-overlay.overlays.default
        # inputs.quickshell.overlays.default  # dmsバンドル版と競合するため無効化
        # openldap のフラッキーなテストをスキップ (bottles の依存)。
        # bottles が使う 32bit 版だけに絞る。64bit 版まで変えるとハッシュが変わり、
        # 依存する kwin や plasma-desktop などが cache.nixos.org から取れず、
        # nixpkgs を更新するたびにソースビルドになる。
        (final: prev: {
          openldap =
            if prev.stdenv.hostPlatform.isi686 then
              prev.openldap.overrideAttrs (_: {
                doCheck = false;
              })
            else
              prev.openldap;
        })
      ];
    in
    # code = _: s: s;
    {
      formatter.x86_64-linux = treefmtEval.config.build.wrapper;

      # エディタ・CI 用の treefmt.toml を生成する。
      # treefmt.nix の設定から formatter コマンドをコマンド名で解決する形で書き出し、
      # リポジトリにコミットして素の treefmt から使えるようにする。
      #   nix build .#treefmt-toml -o treefmt-toml && cp treefmt-toml/treefmt.toml ./
      packages.x86_64-linux.treefmt-toml = treefmt-nix.lib.mkConfigFile pkgs {
        imports = [
          ./treefmt.nix
          {
            settings.formatter.nixfmt.command = "nixfmt";
            settings.formatter.taplo.command = "taplo";
            settings.formatter.deno.command = "deno";
            settings.formatter.stylua.command = "stylua";
          }
        ];
      };

      checks.x86_64-linux = {
        format = treefmtEval.config.build.wrapper;
      };

      nixosConfigurations = {
        raspi = nixpkgs.lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = { inherit inputs; };
          modules = [
            inputs.nixos-hardware.nixosModules.raspberry-pi-3
            inputs.sops-nix.nixosModules.sops
            inputs.hermes-agent.nixosModules.default
            ./raspi/configuration.nix
          ];
        };

        # Orange Pi 5 (RK3588S)。nixos-hardware にモジュールが無いので
        # 汎用 aarch64 として構成し、ブートローダ (mainline U-Boot) と
        # GPT イメージは orangepi5/image.nix で自前で組む。
        orangepi5 = nixpkgs.lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = { inherit inputs; };
          modules = [
            inputs.sops-nix.nixosModules.sops
            # 救援モード (HDMI 自動ログイン + 自動診断)。
            ./orangepi5/rescue.nix
            ({ ... }: {
              orangepi5.rescue.enable = true;
              # fallbackAddress は設定しない (既定の null)。
              # 以前は 192.168.10.50/24 を直接振っていたが、fallback サービスが
              # `nmcli device set <if> managed no` を実行するため、
              # NetworkManager の DHCP が走らず、ルータ接続時に IP が取れない
              # 原因になっていた。有線は NM の DHCP に一本化する。
              # 復旧用の固定 IP がどうしても必要なときは、コンソールで
              # 一時的に `ip addr add` する (設定には戻さない)。
            })
            ./orangepi5/configuration.nix
          ];
        };

        WSL = inputs.nixpkgs.lib.nixosSystem rec {
          system = "x86_64-linux";
          modules = [
            inputs.nixos-wsl.nixosModules.default
            home-manager.nixosModules.home-manager
            {
              system.stateVersion = "24.05";
              wsl.enable = true;
              environment.systemPackages = with pkgs; [
                vim
              ];
            }
          ];
        };

        NixOS = inputs.nixpkgs.lib.nixosSystem rec {
          system = "x86_64-linux";
          modules = [
            # configuration.nix の sops.* (nixbuild.net トークン) に必要。
            # raspi は既に読み込んでいるが、こちらには入っていなかった。
            inputs.sops-nix.nixosModules.sops
            inputs.catppuccin.nixosModules.catppuccin
            inputs.nix-index-database.nixosModules.default
            # home-manager.nixosModules.home-manager
            inputs.xremap.nixosModules.default
            inputs.niri.nixosModules.niri
            # disko.nixosModules.disko
            # ({ config, ... }: {
            #   # system.stateVersion = config.system.stateVersion;
            #   disko.devices.disk.main.imageSize = "10G";
            # })
            ./configuration.nix
            ./comabook/observability.nix
            chaotic.nixosModules.nyx-cache
            # NOTE: nyx-overlay disabled due to replaceStdenv incompatibility with current nixpkgs
            # Re-enable when chaotic-nyx is updated
            # chaotic.nixosModules.nyx-overlay
            chaotic.nixosModules.nyx-registry
            nix-ld.nixosModules.nix-ld
            {
              nixpkgs.overlays = overlays ++ [
                (final: prev: {
                  xremap = inputs.xremap.packages.${system}.default;
                  lem-ncurses = inputs.lem.packages.${system}.lem-ncurses;
                  lem-sdl2 = inputs.lem.packages.${system}.lem-sdl2;
                })
              ];
            }
          ];
          specialArgs = {
            inherit inputs;
          };
        };
      };

      homeConfigurations =
        let
          homeConfigHome = inputs.home-manager.lib.homeManagerConfiguration rec {
            pkgs = import inputs.nixpkgs {
              system = "x86_64-linux";
              config.allowUnfree = true;
            };
            extraSpecialArgs = {
              inherit inputs;
            };
            modules = [
              ./home.nix
              inputs.catppuccin.homeModules.catppuccin
              inputs.sops-nix.homeManagerModules.sops
              inputs.dms.homeModules.dank-material-shell
              inputs.nix-index-database.homeModules.default
              inputs.hister.homeModules.default
              inputs.agent-skills.homeManagerModules.default
              {
                nixpkgs.overlays = overlays ++ [
                  inputs.deploy-rs.overlays.default
                  (final: prev: {
                    # nak = inputs.nak.packages.x86_64-linux.default;
                    ghostty = inputs.ghostty.packages.${system}.default;
                    xremap = inputs.xremap.packages.${pkgs.stdenv.hostPlatform.system}.default;
                    worktrunk = inputs.worktrunk.packages.${system}.default;
                    herdr = inputs.herdr.packages.${system}.default;
                    herdr-transcripts = import ./pkgs/herdr-transcripts {
                      pkgs = final;
                      src = inputs.herdr-transcripts;
                    };
                    herdr-core = import ./pkgs/herdr-core { pkgs = final; };
                    herdr-app = import ./pkgs/herdr-app { pkgs = final; };
                    hunk = inputs.hunk.packages.${system}.default;
                    kakehashi = inputs.kakehashi.packages.${system}.default;
                    # シェル補完の生成は v0.2.3 より後に上流へ入った。次のリリースに
                    # 上げたら overrideAttrs ごと消す。
                    sprout = inputs.sprout.packages.${system}.default.overrideAttrs (old: {
                      nativeBuildInputs = old.nativeBuildInputs ++ [ final.installShellFiles ];
                      postInstall = old.postInstall + ''
                        installShellCompletion --cmd sprout \
                          --bash <($out/bin/sprout completion bash) \
                          --fish <($out/bin/sprout completion fish) \
                          --zsh <($out/bin/sprout completion zsh)
                      '';
                    });
                    shinycolors-jacket = import ./pkgs/shinycolors-jacket { pkgs = final; };
                    inherit omnigent;
                    # paseo.nix が使う (inputs.nixpkgs-paseo のコメント参照)。
                    paseo = inputs.nixpkgs-paseo.legacyPackages.${system}.paseo;
                    # WORKAROUND: nixpkgs (dc6ea02, 2026-12-26) の devenv は、依存する
                    # nix 2.35 が libgit2 2.0 でコンパイルできず壊れている。nixos-unstable 側は
                    # 直っていて cache.nixos.org にビルド済みがあるので、そちらから取る。
                    # nixpkgs の devenv がビルドできるようになったら消す。
                    devenv = inputs.nixpkgs-unstable.legacyPackages.${system}.devenv;
                    # WORKAROUND: 同じく dc6ea02 の ranger は pythonMetadataCheckPhase で落ちる。
                    ranger = inputs.nixpkgs-unstable.legacyPackages.${system}.ranger;
                    # WORKAROUND: conan 2.32.0 は python-dateutil<3 を求めるが nixpkgs は 4.0.0。
                    # nixos-unstable でもビルドできていないので、版の上限だけ外す (pkgs/ort が使う)。
                    conan = prev.conan.overridePythonAttrs (old: {
                      pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "python-dateutil" ];
                    });
                    # WORKAROUND: scancode-toolkit (pkgs/ort が使う) の依存は、nixpkgs 側の版番号と
                    # wheel の版番号の付け方が違い、pythonMetadataCheckPhase で落ちる。
                    # nixos-unstable でも未修正なので、この 3 件だけ検査を外す。
                    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
                      (
                        _: pyprev:
                        nixpkgs.lib.genAttrs [
                          "extractcode-7z"
                          "extractcode-libarchive"
                          "typecode-libmagic"
                        ] (name: pyprev.${name}.overridePythonAttrs { dontCheckPythonMetadata = true; })
                      )
                    ];
                    # WORKAROUND: 本体の nixpkgs の nodejs 26.15 では gemini-cli の node-pty が
                    # コンパイルできない。上流の nixpkgs でビルドした版 (cache.numtide.com に
                    # ある) を使う。
                    llm-agents = prev.llm-agents // {
                      inherit (inputs.llm-agents.packages.${system}) gemini-cli;
                    };
                  })
                ];
              }
            ];
          };

          homeConfigWSL = inputs.home-manager.lib.homeManagerConfiguration rec {
            pkgs = import inputs.nixpkgs {
              system = "x86_64-linux";
              config.allowUnfree = true;
            };
            extraSpecialArgs = {
              inherit inputs;
            };
            modules = [
              # ./home.nix
              ./home-manager/wsl
              inputs.catppuccin.homeModules.catppuccin
              inputs.sops-nix.homeManagerModules.sops
              inputs.nix-index-database.homeModules.default
              {
                nixpkgs.overlays = overlays ++ [
                  (final: prev: {
                    xremap = inputs.xremap.packages.${pkgs.stdenv.hostPlatform.system}.default;
                  })
                ];
              }
            ];
          };
        in
        {
          inherit homeConfigHome homeConfigWSL;
          Home = homeConfigHome;
          WSL = homeConfigWSL;
          # nh home switch の自動検出用 (username = coma, hostname = comabook)
          coma = homeConfigHome;
          "coma@comabook" = homeConfigHome;
        };

      deploy.nodes.raspi = {
        hostname = "raspi.tailbd3ca7.ts.net";
        profiles.system = {
          user = "root";
          sshUser = "coma";
          sshOpts = [
            "-o"
            "IdentitiesOnly=yes"
            "-i"
            "/home/coma/.ssh/id_ed25519"
          ];
          path = deploy-rs.lib.aarch64-linux.activate.nixos self.nixosConfigurations.raspi;
        };
      };

      # Orange Pi 5。Tailscale MagicDNS の名前で指定する (raspi と同じ流儀)。
      # SD イメージ起動後に `tailscale status` で確認済みの実機。
      # NOTE: Tailscale SSH (_magicsidem auth) は deploy 時に追加の web 認証
      # を要求するため、LAN 固定 IP (NetworkManager プロファイルの
      # 192.168.10.250) 経由で接続させる。Tailscale 名に戻す場合は先に
      # tailscale SSH のポリシーを許可した状態で切り替える (2026-11-07 発生)。
      deploy.nodes.orangepi5 = {
        hostname = "192.168.10.250";
        profiles.system = {
          user = "root";
          sshUser = "coma";
          sshOpts = [
            "-o"
            "IdentitiesOnly=yes"
            "-i"
            "/home/coma/.ssh/id_ed25519"
          ];
          path = deploy-rs.lib.aarch64-linux.activate.nixos self.nixosConfigurations.orangepi5;
        };
      };

      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [
          sops
          age

          lua-language-server
          stylua
          nil
        ];

        inputsFrom = [
        ];

        shellHook = ''
          # CLAUDE.md は AGENTS.md への symlink として生成する。指示ファイルを
          # 実体で二重管理すると必ず乖離するため、追跡対象は AGENTS.md のみ。
          repo_root="$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")"
          ln -sfn AGENTS.md "$repo_root/CLAUDE.md"
        '';
      };
    };
}
