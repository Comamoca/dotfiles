# orangepi5 から comabook へ、メトリクスとログを出す側。保存と表示は comabook/observability.nix。
#
# メモリが 3.8GB しかなく、eMMC の I/O も詰まりやすいので、ここには溜める物を置かない。
#
#   - node_exporter (:9100)     ホストのメモリ・PSI・ディスク I/O・systemd ユニットの状態。
#   - glanty の /metrics (:9568) BEAM の組み込みメトリクス (erlang:memory など) と glanty のカウンタ
#                                (ターン・ツール呼び出し・モデル呼び出し・履歴の読み込み)。
#                                glanty-telegram に GLANTY_METRICS_ADDR を渡すと開く。
#   - fluent-bit                 journal を読み、comabook の VictoriaLogs に送る。
#                                glanty が書く 1 行 JSON のイベント ({"glanty_event": ...}) は
#                                フィールドに展開してから送るので、glanty_event:turn_finished の
#                                ように検索できる。
#
# 2 つのポートは tailscale0 にだけ開ける。comabook の VictoriaMetrics が tailnet 越しに取りに来る。
# comabook が落ちている間、メトリクスは欠ける (取りに来る側が居ない)。ログは fluent-bit が
# ディスクに溜めて (上限 256MB)、comabook が戻ったら送り直す。
{ ... }:
let
  # comabook の tailnet アドレス (`tailscale status`)。
  comabook = "100.71.62.7";
  victoriaLogsPort = 9428;
  nodeExporterPort = 9100;
  glantyMetricsPort = 9568;
in
{
  services.prometheus.exporters.node = {
    enable = true;
    port = nodeExporterPort;
    # pressure (PSI) は既定で入っている。systemd はユニットの失敗を数えるのに使う。
    enabledCollectors = [ "systemd" ];
  };

  # glanty-telegram (orangepi5/configuration.nix) に /metrics を開かせる。
  systemd.services.glanty-telegram.environment.GLANTY_METRICS_ADDR = ":${toString glantyMetricsPort}";

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
    nodeExporterPort
    glantyMetricsPort
  ];

  services.fluent-bit = {
    enable = true;
    graceLimit = 30;
    settings = {
      service = {
        grace = 10;
        # 送れない間のバッファ。comabook が落ちていてもログを失わない。
        "storage.path" = "/var/lib/fluent-bit/buffer";
        "storage.sync" = "normal";
        "storage.backlog.mem_limit" = "8M";
        parsers_file = "/etc/fluent-bit/parsers.yaml";
      };
      pipeline = {
        inputs = [
          {
            name = "systemd";
            tag = "journal";
            # coma が動かすもの全部 (glanty-telegram, glanty-watch, glanty-sched-*, それを起動する
            # user の systemd) と、どのユニットでも warning 以上。glanty-sched-* は実行時に登録される
            # ので、ユニット名では絞れない。
            systemd_filter = [
              # coma の uid。users.users.coma.uid は宣言していない (null) が、実機では 1000。
              "_UID=1000"
              "PRIORITY=0"
              "PRIORITY=1"
              "PRIORITY=2"
              "PRIORITY=3"
              "PRIORITY=4"
            ];
            systemd_filter_type = "Or";
            # どこまで読んだかを覚え、再起動しても同じ行を二度送らない。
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
            # MESSAGE が JSON (glanty のイベント) ならフィールドに展開する。それ以外の行はそのまま。
            name = "parser";
            match = "journal";
            key_name = "message";
            parser = "json";
            reserve_data = "on";
            preserve_key = "on";
          }
          {
            # journal の付帯情報のうち、検索に使わない物は送らない (1 行あたり 1KB 近く減る)。
            name = "modify";
            match = "journal";
            add = [ "host orangepi5" ];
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
            host = comabook;
            port = victoriaLogsPort;
            uri = "/insert/jsonline?_stream_fields=host,systemd_unit,systemd_user_unit,syslog_identifier&_msg_field=message&_time_field=date";
            format = "json_lines";
            json_date_key = "date";
            json_date_format = "iso8601";
            compress = "gzip";
            # comabook が戻るまで送り直し続ける。溜める量は上限で切る。
            retry_limit = "no_limits";
            "storage.total_limit_size" = "256M";
          }
        ];
      };
    };
  };

  environment.etc."fluent-bit/parsers.yaml".text = ''
    parsers:
      - name: json
        format: json
  '';

  # module は DynamicUser だけで状態ディレクトリを持たないので足す (journal の位置とバッファ)。
  systemd.services.fluent-bit.serviceConfig = {
    StateDirectory = "fluent-bit";
    # 送れない間に CPU とメモリを食い過ぎないように。
    MemoryMax = "96M";
    Nice = 10;
    IOSchedulingClass = "idle";
  };
}
