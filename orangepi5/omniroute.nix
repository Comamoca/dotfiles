{
  config,
  pkgs,
  ...
}:

# Orange Pi 5 (aarch64, RK3588S 8GB) で OmniRoute を rootless Docker +
# systemd user service で常駐させる。
#
# raspi/omniroute.nix (Pi 3, 928MiB RAM) を Orange Pi 5 向けに移植したもの。
# raspi と違い 8GB あるので Node ヒープはイメージ既定 (1024MiB) のままにして
# zramSwap は入れない。
#
# - 上流イメージ: docker.io/diegosouzapw/omniroute (MIT、linux/arm64 マニフェストあり)
# - dashboard + /v1: 0.0.0.0:20128 (firewall は tailscale0 のみ許可)
# - server API: 127.0.0.1:20129 (ホスト内からのみ)
# - 秘密は secrets/orangepi5/omniroute.yaml (sops)。sops-nix が dotenv を
#   /run/secrets/rendered/omniroute-env へ描画し、compose の env_file が読む。
# - 共有 docker network は作らない (Orange Pi 5 上で omniroute と相乗りする
#   コンテナは現状無い。必要になったら comabook 版 omniroute-network.service
#   の手法を移植する)。
#
# OpenCode Go は有料プランでも quota が egress IP 単位で扱われる既定になって
# いるため、OMNIROUTE_EGRESS_IP_LOCK_PROVIDERS=none でアカウント単位に戻す
# (comabook / raspi と同じ。忘れると 1 アカウントの 429 が同一 IP の全
# アカウントを冷却する)。
#
# 料金情報: omniroute-pricing.service が LiteLLM 同期と
# config/omniroute/pricing-backfill.json の推定料金の冪等な再適用を行う。
# 適用後は読み取りキャッシュ (DB の変化を追従しない) を捨てるため容器を再起動する。
let
  user = "coma";
  homeDirectory = config.users.users.${user}.home;
  dataDir = "${homeDirectory}/.local/share/omniroute";

  omniroutePort = 20128;
  serverPort = 20129;

  # sops-nix が描画する dotenv。compose の env_file にそのまま渡す。
  envFile = config.sops.templates."omniroute-env".path;
  composeFile = "/etc/omniroute/docker-compose.yml";

  docker = "${pkgs.docker}/bin/docker";
  compose = "${pkgs.docker-compose}/bin/docker-compose";

  # ホストから docker cp する料金補完ファイル (comabook / raspi と同じ実体)。
  pricingBackfill = ../config/omniroute/pricing-backfill.json;
  pricingApplyScript = ../config/omniroute/apply-pricing-backfill.mjs;
in
{
  # ---------------------------------------------------------------- 秘密情報
  sops.secrets = {
    "OMNIROUTE_API_KEY" = {
      sopsFile = ../secrets/orangepi5/omniroute.yaml;
      owner = user;
    };
    "INITIAL_PASSWORD" = {
      sopsFile = ../secrets/orangepi5/omniroute.yaml;
      owner = user;
    };
    "REQUIRE_API_KEY" = {
      sopsFile = ../secrets/orangepi5/omniroute.yaml;
      owner = user;
    };
    # Ollama Cloud の API キー。ダッシュボードではなく sops を正本にし、
    # 下の omniroute-ollama-cloud.service が管理 API 経由で登録する。
    "OLLAMA_CLOUD_API_KEY" = {
      sopsFile = ../secrets/orangepi5/omniroute.yaml;
      owner = user;
      # キーをローテーションして deploy したときに再適用する。oneshot の
      # サービスは sops-nix の try-restart (実行中のみ) では起動しないため、
      # 下の path unit が secret の書き換えを監視する。
    };
  };

  # sops-nix はテンプレートを描画するとき、参照した秘密だけを復号して
  # プレースホルダを置換する。実体は /run/secrets/rendered/omniroute-env。
  sops.templates."omniroute-env" = {
    owner = user;
    content = ''
      OMNIROUTE_API_KEY=${config.sops.placeholder."OMNIROUTE_API_KEY"}
      INITIAL_PASSWORD=${config.sops.placeholder."INITIAL_PASSWORD"}
      REQUIRE_API_KEY=${config.sops.placeholder."REQUIRE_API_KEY"}
    '';
  };

  # ------------------------------------------------------------ rootless docker
  # Orange Pi 5 上の docker も rootless で動かす (root デーモンを常駐させない)。
  # newuidmap/newgidmap と subuid 範囲は NixOS 既定で用意される。
  virtualisation.docker.rootless = {
    enable = true;
    # docker CLI が socket を見つけられるよう DOCKER_HOST を既定で入れる。
    setSocketVariable = true;
  };

  # rootlesskit の --copy-up=/etc は namespace 内の /etc/ssl のシンボリック
  # リンクを壊し、レジストリへの TLS 検証が失敗する (docker pull が
  # "certificate signed by unknown authority" で落ちる)。CA をストアから
  # 直接指定して回避する。comabook の docker.service.d/ca.conf と同じ内容。
  systemd.user.services.docker.serviceConfig.Environment = [
    "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
    "SSL_CERT_DIR=${pkgs.cacert}/etc/ssl/certs"
  ];

  # ログインしていなくても user service を起動する。
  users.users.${user}.linger = true;

  # ------------------------------------------------------------------ compose
  environment.etc."omniroute/docker-compose.yml".text = ''
    # OmniRoute orangepi5 スタック (orangepi5/omniroute.nix が生成)。
    name: omniroute

    services:
      redis:
        image: docker.io/library/redis:8.6.5-alpine
        container_name: omniroute-redis
        command: ["redis-server", "--save", "60", "1", "--loglevel", "warning"]
        healthcheck:
          test: ["CMD", "redis-cli", "ping"]
          interval: 10s
          timeout: 5s
          retries: 3
        volumes:
          - redis-data:/data
        mem_limit: 128m
        restart: unless-stopped
        logging:
          driver: json-file
          options:
            max-size: "10m"
            max-file: "3"

      omniroute:
        image: docker.io/diegosouzapw/omniroute:3.8.52
        container_name: omniroute
        env_file: ${envFile}
        environment:
          DATA_DIR: /app/data
          REDIS_URL: redis://redis:6379
          OMNIROUTE_EGRESS_IP_LOCK_PROVIDERS: none
          # 8GB あるのでヒープ上限はイメージ既定 (1024MiB) のまま。
        ports:
          # tailnet へ公開するのは dashboard + /v1 のみ。
          - "${toString omniroutePort}:${toString omniroutePort}"
          # server API はホスト内専用。
          - "127.0.0.1:${toString serverPort}:${toString serverPort}"
        volumes:
          # rootless docker では bind mount の UID 変換が壊れやすいので
          # named volume を使う (comabook / raspi と同じ理由)。
          - omniroute-data:/app/data
        depends_on:
          redis:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "node", "healthcheck.mjs"]
          interval: 30s
          timeout: 5s
          retries: 3
          start_period: 180s
        # ホスト全体の OOM を避けるため、コンテナ側で先に落とす。
        mem_limit: 1536m
        stop_grace_period: 40s
        restart: unless-stopped
        logging:
          driver: json-file
          options:
            max-size: "10m"
            max-file: "3"

    volumes:
      redis-data:
      omniroute-data:
  '';

  # ------------------------------------------------------------ systemd (user)
  systemd.user.services.omniroute = {
    description = "OmniRoute AI gateway (rootless docker compose)";
    after = [
      "network-online.target"
      "docker.service"
    ];
    wants = [ "network-online.target" ];
    requires = [ "docker.service" ];
    wantedBy = [ "default.target" ];
    serviceConfig = {
      # 初回起動時は dataDir がまだ無い。先頭の `-` で「無ければ無視」に
      # しないと systemd が ExecStartPre の前に CHDIR で失敗する。
      WorkingDirectory = "-${dataDir}";
      # user systemd は rootless docker の socket を継承しないため明示する
      # (%t = /run/user/<uid>)。
      Environment = [ "DOCKER_HOST=unix://%t/docker.sock" ];
      ExecStartPre = [
        "${pkgs.coreutils}/bin/mkdir -p ${dataDir}"
        # sops-nix の描画待ち。user unit は system unit (sops-install-secrets)
        # と manager が別なので after で順序を保証できず、ブート直後はまだ
        # 描画されていないことがある。2s × 90 回 (=3 分) 待ってから諦める。
        "${pkgs.bash}/bin/bash -c 'for _ in $(seq 1 90); do test -r ${envFile} && exit 0; sleep 2; done; echo sops-nix template not rendered: ${envFile} >&2; exit 1'"
      ];
      ExecStart = "${compose} -f ${composeFile} up";
      ExecStop = "${compose} -f ${composeFile} down";
      Restart = "on-failure";
      RestartSec = 30;
      # 初回は arm64 イメージ (~1.9GB) の pull と DB migration が走る。
      TimeoutStartSec = "infinity";
    };
  };

  # 料金の同期 + 補完。comabook / raspi と同じく日次で走らせる。
  systemd.user.services.omniroute-pricing = {
    description = "Sync OmniRoute pricing (LiteLLM) and apply local backfill";
    after = [
      "docker.service"
      "omniroute.service"
    ];
    requires = [
      "docker.service"
      "omniroute.service"
    ];
    wantedBy = [ "default.target" ];
    serviceConfig = {
      Type = "oneshot";
      Environment = [ "DOCKER_HOST=unix://%t/docker.sock" ];
      ExecStart = pkgs.writeShellScript "omniroute-pricing-sync" ''
        set -euo pipefail
        docker=${docker}
        # user systemd は rootless docker の socket を継承しない。Environment の
        # %t 展開に頼らず、ここでも明示しておく。
        export DOCKER_HOST="unix://$XDG_RUNTIME_DIR/docker.sock"
        base=http://127.0.0.1:${toString omniroutePort}
        key=$(sed -n 's/^OMNIROUTE_API_KEY=//p' ${envFile})

        # 起動待ち。REQUIRE_API_KEY=true なので認証なしの /v1/models は
        # 常に 401 を返し「起動済み」と区別できない。-o /dev/null で
        # HTTP コードだけ見て、応答が返れば起動済みとみなす。
        for _ in $(seq 1 120); do
          code=$(${pkgs.curl}/bin/curl -sS -m 2 -o /dev/null -w '%{http_code}' \
            "$base/v1/models" || true)
          if [ "$code" != "000" ]; then
            break
          fi
          sleep 5
        done

        ${pkgs.curl}/bin/curl -fsS -m 300 -X POST \
          -H "Authorization: Bearer $key" \
          -H 'content-type: application/json' \
          -d '{"sources":["litellm"]}' \
          "$base/api/pricing/sync" > /dev/null

        # store path をそのまま cp すると、コンテナ内に /nix/store への
        # symlink が残り Node が MODULE_NOT_FOUND で落ちる。解決済みの実体を
        # コンテナの同じディレクトリ内の一時名へコピーしてから mv する
        # (/tmp 経由の mv は overlay を跨いで EXDEV になるため不可)。
        $docker cp -L ${pricingBackfill} omniroute:/app/data/pricing-backfill.json.new
        $docker cp -L ${pricingApplyScript} omniroute:/app/apply-pricing-backfill.mjs.new
        $docker exec omniroute sh -c '
          mv -f /app/data/pricing-backfill.json.new /app/data/pricing-backfill.json
          mv -f /app/apply-pricing-backfill.mjs.new /app/apply-pricing-backfill.mjs
        '
        $docker exec -w /app omniroute node apply-pricing-backfill.mjs

        # 料金の読み取りキャッシュは DB の変更を追従しないので再起動する。
        $docker restart omniroute > /dev/null
      '';
      TimeoutStartSec = "30min";
    };
  };

  systemd.user.timers.omniroute-pricing = {
    description = "Daily OmniRoute pricing sync";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
  };

  # ------------------------------------------------------- Ollama Cloud provider
  # OmniRoute の provider 資格情報は dashboard でしか設定できず、SQLite に
  # 暗号化して保存される。ホストを作り直したときに dashboard を手で触らずに
  # 済むよう、sops のキーを起動時と deploy 時に管理 API 経由で冪等に反映する。
  # 平文のキーはコンテナの環境変数には渡さず、このサービスが API へ
  # POST/PATCH するときだけ使う。
  systemd.services.omniroute-ollama-cloud = {
    description = "Register the Ollama Cloud API key in OmniRoute";
    after = [
      "sops-nix.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    path = with pkgs; [
      coreutils
      curl
      gnused
      jq
    ];
    serviceConfig = {
      Type = "oneshot";
      # 初回起動はイメージ pull と DB migration で数分かかる。
      TimeoutStartSec = "20min";
    };
    script = ''
      set -euo pipefail
      base=http://127.0.0.1:${toString omniroutePort}
      envFile=${envFile}
      keyFile=${config.sops.secrets."OLLAMA_CLOUD_API_KEY".path}

      # sops-nix の描画待ち。system unit 同士なので after で順序は保証されるが、
      # 実体ができるまで念のため待つ。
      for _ in $(seq 1 90); do
        test -r "$envFile" && test -r "$keyFile" && break
        sleep 2
      done

      apiKey=$(sed -n 's/^OMNIROUTE_API_KEY=//p' "$envFile")
      ollamaKey=$(cat "$keyFile")
      auth=(-H "Authorization: Bearer $apiKey" -H 'content-type: application/json')

      # 起動待ち。単にポートが開いたかではなく、管理キーで認証が通る
      # /api/providers が 200 を返すまで待つ (起動途中の 401/503 を
      # 「起動済み」と誤認しない)。
      ready=false
      for _ in $(seq 1 180); do
        if curl -fsS -m 3 -o /dev/null \
          -H "Authorization: Bearer $apiKey" "$base/api/providers"; then
          ready=true
          break
        fi
        sleep 5
      done
      if [ "$ready" != true ]; then
        echo "OmniRoute API did not become ready: $base/api/providers" >&2
        exit 1
      fi

      connectionId=$(curl -fsS -m 10 "''${auth[@]}" "$base/api/providers" \
        | jq -r '.connections[] | select(.provider == "ollama-cloud") | .id' \
        | head -n 1)

      if [ -z "$connectionId" ]; then
        body=$(jq -n --arg key "$ollamaKey" '{
          provider: "ollama-cloud",
          authType: "apikey",
          name: "main",
          apiKey: $key,
          priority: 1,
          providerSpecificData: {autoSync: true, autoFetchModels: true}
        }')
        connectionId=$(curl -fsS -m 30 "''${auth[@]}" -X POST -d "$body" \
          "$base/api/providers" | jq -r '.connection.id')
        echo "created ollama-cloud connection $connectionId"
      else
        echo "found ollama-cloud connection $connectionId"
      fi

      # POST は isActive=false で作るので、既存も含めて有効化し、sops の
      # キーを正本として上書きする。providerSpecificData は丸ごと置き換わる
      # ため、既存の値を読んで必要なフラグだけ足す (validationModelId など
      # サーバ側が補った項目を消さない)。
      specific=$(curl -fsS -m 10 "''${auth[@]}" "$base/api/providers/$connectionId" \
        | jq -c '.connection.providerSpecificData // {} | .autoSync = true | .autoFetchModels = true')
      body=$(jq -n --arg key "$ollamaKey" --argjson specific "$specific" '{
        apiKey: $key,
        isActive: true,
        providerSpecificData: $specific
      }')
      curl -fsS -m 30 "''${auth[@]}" -X PATCH -d "$body" \
        "$base/api/providers/$connectionId" > /dev/null

      # モデル一覧を取り込む。失敗しても次の起動で再試行されるので致命傷にしない。
      curl -fsS -m 120 "''${auth[@]}" -X POST \
        "$base/api/providers/$connectionId/sync-models?mode=import" > /dev/null || true
    '';
  };

  # 起動直後は OmniRoute の起動 (image pull / DB migration) を待つ必要がある
  # ため、boot をブロックせずタイマーで遅らせて実行する。失敗しても 6 時間
  # ごとに再試行する。
  systemd.timers.omniroute-ollama-cloud = {
    description = "Periodic OmniRoute Ollama Cloud provider sync";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "6h";
    };
  };

  # sops-nix が secret を書き換えた瞬間にサービスを起動する。timer の
  # 次回実行 (最大 6 時間後) を待たず、キーをローテーションして deploy
  # した時点で反映される。
  systemd.paths.omniroute-ollama-cloud = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = config.sops.secrets."OLLAMA_CLOUD_API_KEY".path;
  };

  # ------------------------------------------------------------------ network
  # 公開するのは tailnet のみ。rootless docker は rootlesskit がホスト側
  # netns でポートを待ち受けるため、NixOS firewall (INPUT) が効く。rootful
  # docker と違い nat PREROUTING をバイパスしないので、tailscale0 のみ許可
  # すれば LAN からは届かない。
  #
  # Orange Pi 5 は LAN (192.168.10.0/24) 上の他デバイスからも使いたいので
  # eth0 / eth1 も許可する (raspi 版との差分)。
  networking.firewall.interfaces = {
    tailscale0.allowedTCPPorts = [ omniroutePort ];
    eth0.allowedTCPPorts = [ omniroutePort ];
    eth1.allowedTCPPorts = [ omniroutePort ];
  };
}
