{
  config,
  pkgs,
  inputs,
  ...
}:
# weave-os router を systemd (user) + docker compose で常駐させる。
#
# 上流: https://github.com/weave-os/router (flake.nix の weave-router 入力で
# リリースタグ router-v0.2.28 にピン留め)。
#
# 公開コンテナイメージが無いため、同梱 Dockerfile からソースビルドする。
# 初回起動時にイメージビルド (Go + ONNX、Jina 埋め込みモデル約 162MB を
# HuggingFace から取得) が走るため数分かかる。
#
# 上流の docker-compose.yml は DEV 専用のため、パスだけを Nix ストア
# (読み取り専用) と書き込み可能な capture ディレクトリへ差し替えたものを
# ここで生成する。上流プロバイダは omniroute (OpenAI 互換のローカル
# ゲートウェイ、共有 docker network 経由で http://omniroute:20128/v1) を使う。
#
# ルーティング候補は omniroute が解決できる auto + 5 モデル
# (deepseek-v4.1-flash / glm-5.3-flash / qwen3.8-flash /
#  deepseek-v4-pro-0813 / kimi-k2.7-code) に絞る。
# その他の OpenRouter 紐付けモデル (glm-5.3 / kimi-k3.1-pro を含む) は
# ROUTER_EXCLUDED_MODELS で除外する。
# auto は擬似 ID: ルーターの REQUEST model は advisory なので、クライアントの
# 既定モデルを weave/auto にすると cluster スコアラーが全候補から自動選択する。
#
# カタログ ID はそのままでは omniroute (OpenAI 互換ローカルゲートウェイ) に
# 通らないが、ROUTER_MODEL_ID_MAP は OpenRouter クライアントにだけ適用され、
# 変換後の unprefixed 名 (deepseek-v4.1-flash 等) を omniroute が解決する。
#
# 必要な秘密情報は secrets/weave-os.env (sops) にあり、
# /run/user/1000/weave-os.env として compose の env_file から読まれる。
#   OPENROUTER_API_KEY  = omniroute の API キー
#   OPENROUTER_BASE_URL = http://omniroute:20128/v1 (共有 docker network 経由)
#   (環境変数名は互換性のため OPENROUTER_BASE_URL のまま変更しない)
let
  homeDirectory = config.home.homeDirectory;
  # ルーターのソース。上流 (flake 入力 weave-router) にローカルパッチを当てた
  # ものを compose のビルドコンテキストにする。
  #
  # openaicompat パッチについて:
  #   x-opencode-session ヘッダ注入パッチは opencode-go 向けに書かれたものだが、
  #   omniroute はこのヘッダを無視するため実質 no-op (無害) である。
  #   パッチは残しているが、omniroute 移行後は動作に影響しない。
  #   internal/providers/openaicompat/client.go の上流リクエスト構築直後に、
  #   元リクエストから会話セッション ID を取り直して注入している。
  #
  # 6つの置換 (すべて --replace-fail) と roster への jq パッチは、タグを上げて置換対象が変わると
  # ビルドが落ちる (= パッチの再確認を促す)。タグ更新時は必ず全置換を見直す。
  routerSrc = pkgs.runCommand "weave-router-src" { } ''
    cp -r ${inputs.weave-router} $out
    chmod -R u+w $out
    f=$out/internal/providers/openaicompat/client.go

    # 上流リクエスト構築直後の呼び出し。proxyTo / Passthrough の両経路に入る。
    substituteInPlace "$f" --replace-fail \
      $'c.applyDefaultHeaders(upstream)' \
      $'c.applyDefaultHeaders(upstream)\n\tinjectOpenCodeSessionHeader(upstream, r)'

    # ヘルパー本体を applyProtectedHeaders の直後に追加。
    substituteInPlace "$f" --replace-fail \
      $'func (c *Client) applyProtectedHeaders(req *http.Request) {\n\tfor k, vs := range c.protectedHeaders {\n\t\treq.Header[http.CanonicalHeaderKey(k)] = append([]string(nil), vs...)\n\t}\n}' \
      $'func (c *Client) applyProtectedHeaders(req *http.Request) {\n\tfor k, vs := range c.protectedHeaders {\n\t\treq.Header[http.CanonicalHeaderKey(k)] = append([]string(nil), vs...)\n\t}\n}\n\n// injectOpenCodeSessionHeader は OpenCode Go が必須とする x-opencode-session を\n// 上流リクエストへ注入する (無いと MissingSessionID で 400)。ルーターは受信ヘッダを\n// 上流へ転送しないため、元リクエストのセッションヘッダから取り直し、無ければ\n// 定数で存在だけ保証する。opencode.ai 以外の上流には付けない。\nfunc injectOpenCodeSessionHeader(upstream, inbound *http.Request) {\n\tif !strings.HasSuffix(upstream.URL.Host, "opencode.ai") {\n\t\treturn\n\t}\n\tif upstream.Header.Get("X-Opencode-Session") != "" {\n\t\treturn\n\t}\n\tsid := requestcontext.OpenCodeSessionIDFromHeaders(inbound.Header)\n\tif sid == "" {\n\t\tsid = requestcontext.SessionIDFromHeaders(inbound.Header)\n\t}\n\tif sid == "" {\n\t\tsid = "weave-router"\n\t}\n\tupstream.Header.Set("X-Opencode-Session", sid)\n}'

    # --- パッチ2: Anthropic ベースラインフェイルオフは認証情報があるときだけ ---
    # リクエスト元 (pi / jcode 等) に Anthropic の資格情報が無いのにフェイルオフが
    # 走ると、ルーターキーが x-api-key として api.anthropic.com へ渡り 401 が
    # そのままクライアントに返る (本来のエラーも隠れる)。ベースライン再試行の
    # 前提条件に「Anthropic へ出せる資格情報が在る」ことを足す。Claude Code は
    # OAuth 資格を持つので従来どおりフォールバックできる。
    sv=$out/internal/proxy/service.go
    substituteInPlace "$sv" --replace-fail \
      $'\t\tsiblingFitsContext(baselineModel, providers.ProviderAnthropic, overflowEstimate, env.SignatureTokenSavings(), outputReserve)\n\tbaselineEligible := !routeRes.AuthoritativePerTurn && baselineViable' \
      $'\t\tsiblingFitsContext(baselineModel, providers.ProviderAnthropic, overflowEstimate, env.SignatureTokenSavings(), outputReserve) &&\n\t\ts.anthropicBaselineHasCredentials(ctx, r.Header)\n\tbaselineEligible := !routeRes.AuthoritativePerTurn && baselineViable'

    substituteInPlace "$sv" --replace-fail \
      $'// resolveAndInjectCredentials resolves credentials for the selected provider' \
      $'// anthropicBaselineHasCredentials はベースライン再試行先の Anthropic が実際に\n// 認証できる資格情報 (デプロイキー / BYOK / クライアント資格 / サブスクトークン) を\n// 持つかを返す。無ければ再試行せず、元のルーティング失敗をそのまま返す。\nfunc (s *Service) anthropicBaselineHasCredentials(ctx context.Context, header http.Header) bool {\n\tif s.deploymentKeyedProviders != nil {\n\t\tif _, ok := s.deploymentKeyedProviders[providers.ProviderAnthropic]; ok {\n\t\t\treturn true\n\t\t}\n\t}\n\tif byok := BuildCredentialsMap(externalKeysFromContext(ctx)); byok != nil {\n\t\tif _, ok := byok[providers.ProviderAnthropic]; ok {\n\t\t\treturn true\n\t\t}\n\t}\n\tif ExtractClientCredentials(providers.ProviderAnthropic, header) != nil {\n\t\treturn true\n\t}\n\treturn subscriptionCredsFromToken(anthropicSubscriptionFromContext(ctx)) != nil\n}\n\n// resolveAndInjectCredentials resolves credentials for the selected provider'

    # --- パッチ3: glm-5.3-flash に OpenRouter バインディングを追加 ---
    # ルーターのカタログ行は OpenRouter クライアント経由でしか omniroute へ
    # 到達しない (ROUTER_MODEL_ID_MAP の適用先は OpenRouter クライアントだけ)。
    # 上流の glm-5.3-flash は Fireworks までのバインディングしか持たないため、
    # 最後の Fireworks バインディングの直後に OpenRouter を足す。
    cat=$out/internal/router/catalog/catalog.go
    substituteInPlace "$cat" --replace-fail \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/glm-5p3-flash",\n\t\t\tPrice: Pricing{InputUSDPer1M: 0.150, OutputUSDPer1M: 0.500, CacheReadMultiplier: 0.03 / 0.150}},' \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/glm-5p3-flash",\n\t\t\tPrice: Pricing{InputUSDPer1M: 0.150, OutputUSDPer1M: 0.500, CacheReadMultiplier: 0.03 / 0.150}},\n\t\t{Provider: providers.ProviderOpenRouter, Price: Pricing{InputUSDPer1M: 0.150, OutputUSDPer1M: 0.500, CacheReadMultiplier: 0.10}},'

    # --- パッチ4: qwen3.8-flash のカタログ行を追加 ---
    # 上流カタログに qwen3.8-flash が存在しないため、OpenRouter (= omniroute)
    # バインディングだけを持つ行を deepseek-v4-flash の直前に挿入する。
    substituteInPlace "$cat" --replace-fail \
      $'\t{ID: "deepseek/deepseek-v4-flash"' \
      $'\t{ID: "qwen/qwen3.8-flash", Source: SourceOpenSource, Tier: TierLow, ContextWindow: 1_048_576, ImageInput: ImageInputUnsupported, Providers: []ProviderBinding{\n\t\t{Provider: providers.ProviderOpenRouter, Price: Pricing{InputUSDPer1M: 0.100, OutputUSDPer1M: 0.400, CacheReadMultiplier: 0.10}},\n\t}},\n\t{ID: "deepseek/deepseek-v4-flash"'

    # --- パッチ6: kimi-k2.7 に OpenRouter バインディングを追加 ---
    # 上流行は Fireworks バインディングしか持たない。この環境では
    # Fireworks の鍵が無い (env-keyed は OpenRouter のみ) ため、binding が
    #1つでも追加されないと force もオートルーティングも解決できない。
    # 単価は上流の Fireworks 行と同じ (omniroute 実測 0.95/4.00)。
    substituteInPlace "$cat" --replace-fail \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/kimi-k2p7-code",\n\t\t\tPrice: Pricing{InputUSDPer1M: 0.950, OutputUSDPer1M: 4.000, CacheReadMultiplier: 0.20}},\n\t}},' \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/kimi-k2p7-code",\n\t\t\tPrice: Pricing{InputUSDPer1M: 0.950, OutputUSDPer1M: 4.000, CacheReadMultiplier: 0.20}},\n\t\t{Provider: providers.ProviderOpenRouter, Price: Pricing{InputUSDPer1M: 0.950, OutputUSDPer1M: 4.000, CacheReadMultiplier: 0.10}},\n\t}},'

    # --- パッチ7: glm-5.3 に OpenRouter バインディングを追加 ---
    # patch 6 と同様。単価は上流の Fireworks 行と同じ (omniroute 実測 1.40/4.40)。
    substituteInPlace "$cat" --replace-fail \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/glm-5p3",\n\t\t\tPrice: Pricing{InputUSDPer1M: 1.400, OutputUSDPer1M: 4.400, CacheReadMultiplier: 0.26 / 1.400}},\n\t}},' \
      $'\t\t{Provider: providers.ProviderFireworks, UpstreamID: "accounts/fireworks/models/glm-5p3",\n\t\t\tPrice: Pricing{InputUSDPer1M: 1.400, OutputUSDPer1M: 4.400, CacheReadMultiplier: 0.26 / 1.400}},\n\t\t{Provider: providers.ProviderOpenRouter, Price: Pricing{InputUSDPer1M: 1.400, OutputUSDPer1M: 4.400, CacheReadMultiplier: 0.26}},\n\t}},'

    # --- パッチ8: kimi-k3.1-pro のカタログ行を追加 ---
    # 上流カタログ (v0.2.28) に kimi-k3.1-pro が存在しないため、OpenRouter
    # バインディングだけの行を kimi-k3 の直前に挿入する。単価は omniroute
    # 実測 2.00/10.00。Tier は k3 と同じ TierHigh。
    substituteInPlace "$cat" --replace-fail \
      $'\t{ID: "moonshotai/kimi-k3", Source: SourceOpenSource, Tier: TierHigh, ContextWindow: 1_048_576, Providers: []ProviderBinding{' \
      $'\t{ID: "moonshotai/kimi-k3.1-pro", Source: SourceOpenSource, Tier: TierHigh, ContextWindow: 1_048_576, Providers: []ProviderBinding{\n\t\t{Provider: providers.ProviderOpenRouter, Price: Pricing{InputUSDPer1M: 2.000, OutputUSDPer1M: 10.000, CacheReadMultiplier: 0.10}},\n\t}},\n\t{ID: "moonshotai/kimi-k3", Source: SourceOpenSource, Tier: TierHigh, ContextWindow: 1_048_576, Providers: []ProviderBinding{'

    # --- パッチ5: cluster bundle の roster にモデルを追加 ---
    # ルーティング候補は catalog ではなく cluster bundle
    # (internal/router/cluster/artifacts/<ver>/model_registry.json) の
    # deployed_models と、それに対応する model_features.json から作られる。
    # v0.75 の roster に無いままだと ROUTER_EXCLUDED_MODELS で他を除外した
    # 時点で候補が空になるため、既存モデルの行と特徴量を複製して roster に
    # 足す。provider は catalog 側の OpenRouter バインディングで解決されるの
    # で openrouter を書く。bench_column と特徴量は donor の複製 (スコアリング
    # 上の近似) で、model_features.json は全 deployed モデル分の行が必須という
    # ロード時検証を満たすためにも要る。kimi-k2.7 は donor 自身が在籍するため
    # クローン不要。glm-5.3 / kimi-k3.1-pro は候補から外した (除外リストへ)
    # ため roster にも登録しない。
    v=$out/internal/router/cluster/artifacts/$(cat $out/internal/router/cluster/artifacts/latest)
    jq=${pkgs.jq}/bin/jq
    for pair in \
      "deepseek/deepseek-v4-flash:deepseek/deepseek-v4.1-flash" \
      "z-ai/glm-5.2:z-ai/glm-5.3-flash" \
      "qwen/qwen3.7-plus:qwen/qwen3.8-flash" \
      "deepseek/deepseek-v4-pro:deepseek/deepseek-v4-pro-0813"; do
      src=''${pair%%:*}
      dst=''${pair##*:}
      "$jq" --arg src "$src" --arg dst "$dst" \
        '.deployed_models += [(.deployed_models[] | select(.model == $src) | .model = $dst | .provider = "openrouter")]' \
        "$v/model_registry.json" > "$v/model_registry.json.tmp"
      mv "$v/model_registry.json.tmp" "$v/model_registry.json"
      "$jq" --arg src "$src" --arg dst "$dst" \
        '.models[$dst] = .models[$src]' \
        "$v/model_features.json" > "$v/model_features.json.tmp"
      mv "$v/model_features.json.tmp" "$v/model_features.json"
      # model_axes / quality_means は model_features より先に全 deployed
      # モデル分の行が検証されるので、こちらにも複製行を足す。
      "$jq" --arg src "$src" --arg dst "$dst" \
        '.axes[$dst] = .axes[$src]' \
        "$v/model_axes.json" > "$v/model_axes.json.tmp"
      mv "$v/model_axes.json.tmp" "$v/model_axes.json"
      "$jq" --arg src "$src" --arg dst "$dst" \
        '.quality_means |= with_entries(.value = (.value + {($dst): .value[$src]}))' \
        "$v/quality_means.json" > "$v/quality_means.json.tmp"
      mv "$v/quality_means.json.tmp" "$v/quality_means.json"
    done
  '';
  # compose の作業ディレクトリ (書き込み可能)。
  dataDir = "${homeDirectory}/.local/share/weave-os";
  captureDir = "${dataDir}/router-captures";
  # sops が展開する env ファイル (home.nix の sops.secrets."weave-os")。
  envFile = "/run/user/1000/weave-os.env";

  composeFile = pkgs.writeText "weave-os-docker-compose.yml" ''
    # weave-os router ローカルスタック (home-manager / weave-os.nix が生成)。
    # 上流 compose をベースに、パスのみ Nix ストアと書き込み可能領域へ変更。
    name: weave-os

    services:
      postgres:
        image: postgres:15-alpine
        environment:
          POSTGRES_USER: router
          POSTGRES_PASSWORD: router
          POSTGRES_DB: router
        healthcheck:
          test: ["CMD-SHELL", "pg_isready -U router -d router"]
          interval: 1s
          timeout: 3s
          retries: 30
        volumes:
          - router_postgres_data:/var/lib/postgresql/data
          - ${routerSrc}/db/init:/docker-entrypoint-initdb.d:ro
        # クラッシュ時に自動復帰 (上流 compose はポリシー未設定のまま落ちっぱなしだった)。
        restart: unless-stopped
        # docker の json ログは上限が無いため回転をかける (全サービス共通)。
        logging: &weave-logging
          driver: json-file
          options:
            max-size: "10m"
            max-file: "3"

      pubsub-emulator:
        image: gcr.io/google.com/cloudsdktool/google-cloud-cli:emulators
        entrypoint: ["/entrypoint.sh"]
        environment:
          PUBSUB_PROJECT_ID: router-local
          PUBSUB_TOPIC_ROUTER_INVALIDATION: router-installation-invalidate
        volumes:
          - ${routerSrc}/db/pubsub/entrypoint.sh:/entrypoint.sh:ro
        healthcheck:
          test: ["CMD-SHELL", "curl -sf http://localhost:8085 >/dev/null || exit 1"]
          interval: 2s
          timeout: 3s
          retries: 30
        restart: unless-stopped
        logging: *weave-logging

      migrate:
        image: migrate/migrate:v4.17.1
        depends_on:
          postgres:
            condition: service_healthy
        volumes:
          - ${routerSrc}/db/migrations:/migrations
        command:
          - "-path=/migrations"
          - "-database=postgres://router:router@postgres:5432/router?sslmode=disable&search_path=router"
          - "up"
        restart: "no"

      server:
        image: router-server
        build:
          context: ${routerSrc}
        depends_on:
          postgres:
            condition: service_healthy
          migrate:
            condition: service_completed_successfully
          pubsub-emulator:
            condition: service_healthy
        env_file:
          - path: ${envFile}
            required: false
        environment:
          DATABASE_URL: postgres://router:router@postgres:5432/router?sslmode=disable
          PORT: "8080"
          ROUTER_ONNX_ASSETS_DIR: /opt/router/assets
          ROUTER_ONNX_LIBRARY_DIR: /usr/lib
          PUBSUB_EMULATOR_HOST: pubsub-emulator:8085
          PUBSUB_PROJECT_ID: router-local
          PUBSUB_TOPIC_ROUTER_INVALIDATION: router-installation-invalidate
          PUBSUB_SUBSCRIPTION_ROUTER_INVALIDATION: router-installation-invalidate
          ROUTER_HTTP_CAPTURE_LISTEN_HOST: "0.0.0.0"
          # ルーティング候補は omniroute が解決できる auto + 5 モデルに固定する。
          # auto は擬似 ID (REQUEST model は advisory なのでスコアラーが全候補
          # から選ぶ)。値は check script (--map-values) の到達性確認に使う
          # OmniRoute 生名で、auto は決して OpenRouter 経由で送信されないため
          # deepseek-v4.1-flash (到達可能) を当てておく。マップは OpenRouter
          # クライアントにだけ適用され、変換後の unprefixed 名を omniroute が
          # 解決する (vendor/model 形式は解釈されない)。
          ROUTER_MODEL_ID_MAP: "auto=deepseek-v4.1-flash,deepseek/deepseek-v4.1-flash=deepseek-v4.1-flash,z-ai/glm-5.3-flash=glm-5.3-flash,qwen/qwen3.8-flash=qwen3.8-flash,deepseek/deepseek-v4-pro-0813=deepseek-v4-pro,moonshotai/kimi-k2.7=kimi-k2.7-code"
          # 上記以外で OpenRouter バインディングを持つ残りの ID を候補から外す。
          # v4-pro (bare) は retired 0423 ビルドで TierUnknown のため候補外
          # (TierMid の 0813 を代わりに登録)。kimi-k2.7 / glm-5.3 はバインディ
          # ング追加パッチ (パッチ6/7) で復帰していたが、候補を 5 モデルに絞る
          # ため glm-5.3 と kimi-k3.1-pro はマップから外して除外に戻した。
          ROUTER_EXCLUDED_MODELS: "deepseek/deepseek-v4-flash,deepseek/deepseek-v4-pro,inclusionai/ling-3.0-flash,minimax/minimax-m2.7,minimax/minimax-m3,mistralai/mistral-small-2603,moonshotai/kimi-k2.5,moonshotai/kimi-k2.6,moonshotai/kimi-k3,moonshotai/kimi-k3.1-pro,qwen/qwen3-235b-a22b-2507,qwen/qwen3-30b-a3b-instruct-2507,qwen/qwen3-coder,qwen/qwen3-coder-next,qwen/qwen3-next-80b-a3b-instruct,qwen/qwen3.5-flash-02-23,qwen/qwen3.6-35b-a3b,xiaomi/mimo-v2.5-pro,xiaomi/mimo-v2.6-flash,xiaomi/mimo-v2.6-pro,z-ai/glm-5,z-ai/glm-5.1,z-ai/glm-5.3"
          # probe / title / compaction のハードピン。既定の deepseek-v4-flash は
          # 除外済みかつ上流がクレジット切れなので候補内の glm-5.3-flash にする。
          # ROUTER_HARD_PIN_MODEL だけだとプロバイダ既定が anthropic
          # (claude-haiku-4-5) になり資格情報が無いため、PROVIDER も明示する。
          ROUTER_HARD_PIN_MODEL: "z-ai/glm-5.3-flash"
          ROUTER_HARD_PIN_PROVIDER: "openrouter"
        volumes:
          - ${captureDir}:/router-captures
        ports:
          # host 側は 18080 (web 開発で 8080 が衝突しやすいため)。コンテナ内 PORT=8080 のまま。
          - "127.0.0.1:18080:8080"
        networks:
          # omniroute へは共有外部ネットワーク (omniroute.nix で external: true
          # / name: omniroute として宣言) 経由で接続する。ホストの
          # 127.0.0.1:20128 は rootlesskit の host 側 loopback にしか出ていない
          # ため、コンテナからは 127.0.0.1 / gateway どちらでも届かない。
          # default は残す (postgres / pubsub-emulator の名前解決に必要)。
          - default
          - omniroute
        restart: unless-stopped
        logging: *weave-logging

      seed:
        image: router-seed
        build:
          context: ${routerSrc}
          target: seed-runtime
        depends_on:
          postgres:
            condition: service_healthy
          migrate:
            condition: service_completed_successfully
        environment:
          DATABASE_URL: postgres://router:router@postgres:5432/router?sslmode=disable
        profiles:
          - tools
        restart: "no"

    volumes:
      router_postgres_data:

    networks:
      # omniroute は omniroute.nix 側で external network "omniroute" として共有
      # されている (systemd.user.services.omniroute-network が docker network
      # create omniroute する)。server だけ参加させ、postgres / pubsub は
      # default のままにする。
      omniroute:
        external: true
        name: omniroute
  '';

  # 初回セットアップ用: インストール + rk_ キーを発行して表示する。
  #   ~/.local/share/weave-os/seed.sh
  seedScript = pkgs.writeShellScript "weave-os-seed.sh" ''
    set -euo pipefail
    export DOCKER_HOST="unix://''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/docker.sock"
    exec ${pkgs.docker-compose}/bin/docker-compose \
      -f ${dataDir}/docker-compose.yml run --rm seed
  '';

  compose = "${pkgs.docker-compose}/bin/docker-compose";
in
{
  # systemd の switch 時に新規/更新ユニットを起動する。
  systemd.user.startServices = "sd-switch";

  # compose 定義と seed スクリプトを書き込み可能領域へ配置する。
  home.file.".local/share/weave-os/docker-compose.yml".source = composeFile;
  home.file.".local/share/weave-os/seed.sh".source = seedScript;

  systemd.user.services.weave-os = {
    Unit = {
      Description = "weave-os router (docker compose: postgres + pubsub + server)";
      After = ["network-online.target" "sops-nix.service"];
      Wants = ["network-online.target"];
    };
    Service = {
      WorkingDirectory = dataDir;
      ExecStartPre = [
        "${pkgs.coreutils}/bin/mkdir -p ${dataDir} ${captureDir}"
      ];
      ExecStart = "${compose} -f ${dataDir}/docker-compose.yml up";
      ExecStop = "${compose} -f ${dataDir}/docker-compose.yml down";
      # rootless docker のソケットは systemd ユーザーサービスへ環境変数として
      # 継承されないため明示する (%t = /run/user/<uid>)。
      Environment = [
        "DOCKER_HOST=unix://%t/docker.sock"
      ];
      Restart = "on-failure";
      RestartSec = 30;
      # 初回のイメージビルド中にタイムアウトしないようにする。
      TimeoutStartSec = "infinity";
    };
    Install.WantedBy = ["default.target"];
  };
}
