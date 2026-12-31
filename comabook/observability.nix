# comabook で orangepi5 (と glanty) のメトリクスとログを保存して見る。出す側は orangepi5/observability.nix。
#
#   - VictoriaMetrics (127.0.0.1:8428)  orangepi5 の node_exporter (:9100) と glanty の /metrics (:9568) を
#                                        tailnet 越しに 30 秒ごとに取りに行く。180 日保存。
#   - VictoriaLogs (:9428)               orangepi5 の fluent-bit が journal を送ってくる。60 日 / 10GiB まで。
#                                        firewall は tailscale0 を信頼しているので、tailnet からだけ届く。
#   - Grafana (:10300, tailnet のみ)     上の 2 つをデータソースにし、glanty のダッシュボードを置く。
#                                        匿名で閲覧と Explore ができる。設定の変更は admin でログインする。
#
# comabook 自身のサービスも同じ所に溜める (ダッシュボードは services-dashboard.nix)。
#
#   - unit-metrics.service              system と coma の user の systemd サービスの状態を 15 秒ごとに
#                                        /var/lib/unit-metrics/units.prom に書く (unit-metrics.sh)。
#   - node_exporter (127.0.0.1:9100)    ホストのメトリクスと、上のファイル (textfile collector)。
#   - fluent-bit                         comabook の journal のうち warning 以上を VictoriaLogs に送る。
#
# 見る: http://100.71.62.7:10300/d/glanty (Android など tailnet の端末からも)。
#       http://100.71.62.7:10300/d/comabook-services (comabook のサービス)。
# comabook 上なら http://127.0.0.1:10300/d/glanty 。どちらの DB にも comabook 上で素の UI がある:
#   http://127.0.0.1:8428/vmui (メトリクス)、http://127.0.0.1:9428/select/vmui (ログ)。
# ログの例 (LogsQL):
#   glanty_event:turn_finished stop:turn_limit
#   glanty_event:tool_failed | stats by (tool) count()
#   glanty_event:task_finished outcome:failed
{ config, pkgs, ... }:
let
  orangepi5 = "100.90.33.15";
  comabook = "100.71.62.7";
  metricsUid = "victoriametrics";
  logsUid = "victorialogs";

  unitMetricsDir = "/var/lib/unit-metrics";
  unitMetrics = pkgs.writeShellApplication {
    name = "unit-metrics";
    runtimeInputs = [
      config.systemd.package
      pkgs.gawk
      pkgs.coreutils
    ];
    text = builtins.readFile ./unit-metrics.sh;
  };
in
{
  services.victoriametrics = {
    enable = true;
    listenAddress = "127.0.0.1:8428";
    retentionPeriod = "180d";
    prometheusConfig = {
      global.scrape_interval = "30s";
      scrape_configs = [
        {
          job_name = "node";
          static_configs = [
            {
              targets = [ "${orangepi5}:9100" ];
              labels.host = "orangepi5";
            }
            {
              targets = [ "127.0.0.1:9100" ];
              labels.host = "comabook";
            }
          ];
        }
        {
          job_name = "glanty";
          static_configs = [
            {
              targets = [ "${orangepi5}:9568" ];
              labels.host = "orangepi5";
            }
          ];
        }
      ];
    };
  };

  services.victorialogs = {
    enable = true;
    listenAddress = ":9428";
    extraOptions = [
      "-retentionPeriod=60d"
      "-retention.maxDiskSpaceUsageBytes=10GiB"
    ];
  };

  services.grafana = {
    enable = true;
    declarativePlugins = with pkgs.grafanaPlugins; [
      victoriametrics-metrics-datasource
      victoriametrics-logs-datasource
    ];
    settings = {
      # 全インターフェースで待ち受けるが、firewall が通すのは tailscale0 (configuration.nix の
      # trustedInterfaces) だけなので、届くのは自分と tailnet の端末 (Android など) から。
      # tailnet アドレスに bind しないのは、tailscaled より先に起動すると listen に失敗するから。
      server = {
        http_addr = "0.0.0.0";
        http_port = 10300;
        root_url = "http://${comabook}:10300/";
      };
      # 届くのは tailnet の自分の端末だけなので、閲覧は匿名で通す。
      "auth.anonymous" = {
        enabled = true;
        org_role = "Viewer";
      };
      # Viewer にも Explore (ログの検索) を許す。
      users.viewers_can_edit = true;
      # 鍵は store に置かず、初回起動時に作ったファイルから読む。
      security.secret_key = "$__file{/var/lib/grafana/secret_key}";
      analytics.reporting_enabled = false;
    };
    provision = {
      enable = true;
      datasources.settings = {
        apiVersion = 1;
        datasources = [
          {
            name = "VictoriaMetrics";
            uid = metricsUid;
            # Grafana 13 は Prometheus データソースを同梱しないので、VictoriaMetrics のプラグインで読む。
            type = "victoriametrics-metrics-datasource";
            url = "http://127.0.0.1:8428";
            isDefault = true;
          }
          {
            name = "VictoriaLogs";
            uid = logsUid;
            type = "victoriametrics-logs-datasource";
            url = "http://127.0.0.1:9428";
          }
        ];
      };
      dashboards.settings = {
        apiVersion = 1;
        providers = [
          {
            name = "glanty";
            options.path = pkgs.writeTextDir "glanty.json" (
              builtins.toJSON (import ./glanty-dashboard.nix { inherit metricsUid logsUid; })
            );
          }
          {
            name = "comabook-services";
            options.path = pkgs.writeTextDir "comabook-services.json" (
              builtins.toJSON (import ./services-dashboard.nix { inherit metricsUid logsUid; })
            );
          }
        ];
      };
    };
  };

  systemd.services.grafana.preStart = ''
    if [ ! -s /var/lib/grafana/secret_key ]; then
      umask 077
      ${pkgs.openssl}/bin/openssl rand -hex 32 > /var/lib/grafana/secret_key
    fi
  '';

  # ---- comabook 自身のサービス ----

  # user のサービスは coma の user manager に聞くので coma で動かす。coma の uid は宣言していない
  # (null) が、実機では 1000 (orangepi5/observability.nix と同じ)。linger 済みなので user manager は
  # ログインしていなくても居る。
  systemd.services.unit-metrics = {
    description = "Export systemd service states for node_exporter";
    wantedBy = [ "multi-user.target" ];
    after = [ "user@1000.service" ];
    environment.XDG_RUNTIME_DIR = "/run/user/1000";
    serviceConfig = {
      User = "coma";
      StateDirectory = "unit-metrics";
      StateDirectoryMode = "0755";
      ExecStart = "${unitMetrics}/bin/unit-metrics ${unitMetricsDir} 15";
      Restart = "always";
      RestartSec = 10;
      Nice = 10;
    };
  };

  services.prometheus.exporters.node = {
    enable = true;
    # VictoriaMetrics が同じホストから取るだけなので外には開けない。
    listenAddress = "127.0.0.1";
    port = 9100;
    extraFlags = [ "--collector.textfile.directory=${unitMetricsDir}" ];
  };

  # orangepi5/observability.nix と同じ形。送り先が同じホストなので、溜めるバッファは小さくてよい。
  services.fluent-bit = {
    enable = true;
    graceLimit = 30;
    settings = {
      service = {
        grace = 10;
        "storage.path" = "/var/lib/fluent-bit/buffer";
        "storage.sync" = "normal";
        "storage.backlog.mem_limit" = "8M";
      };
      pipeline = {
        inputs = [
          {
            name = "systemd";
            tag = "journal";
            # comabook は coma の user サービス (niri, emacs, エージェント類) の出力が多いので、
            # uid では絞らず warning 以上だけを送る。
            systemd_filter = [
              "PRIORITY=0"
              "PRIORITY=1"
              "PRIORITY=2"
              "PRIORITY=3"
              "PRIORITY=4"
            ];
            systemd_filter_type = "Or";
            db = "/var/lib/fluent-bit/journal.db";
            read_from_tail = "on";
            strip_underscores = "on";
            lowercase = "on";
            "storage.type" = "filesystem";
            mem_buf_limit = "8M";
          }
        ];
        filters = [
          {
            # journal の付帯情報のうち、検索に使わない物は送らない。
            name = "modify";
            match = "journal";
            add = [ "host comabook" ];
            remove_wildcard = [
              "audit_"
              "cap_"
              "selinux_"
              "source_"
              "systemd_cgroup"
              "systemd_slice"
              "systemd_invocation_id"
              "systemd_owner_uid"
              "runtime_scope"
              "stream_id"
              "boot_id"
              "machine_id"
              "cmdline"
              "exe"
              "transport"
              "invocation_id"
              "user_invocation_id"
            ];
          }
        ];
        outputs = [
          {
            name = "http";
            match = "journal";
            host = "127.0.0.1";
            port = 9428;
            uri = "/insert/jsonline?_stream_fields=host,systemd_unit,systemd_user_unit,syslog_identifier&_msg_field=message&_time_field=date";
            format = "json_lines";
            json_date_key = "date";
            json_date_format = "iso8601";
            compress = "gzip";
            retry_limit = "no_limits";
            "storage.total_limit_size" = "64M";
          }
        ];
      };
    };
  };

  systemd.services.fluent-bit = {
    after = [ "victorialogs.service" ];
    serviceConfig = {
      StateDirectory = "fluent-bit";
      MemoryMax = "96M";
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
}
