# glanty と orangepi5 のダッシュボード。comabook/observability.nix が Grafana に配る。
{ metricsUid, logsUid }:
let
  metrics = {
    type = "victoriametrics-metrics-datasource";
    uid = metricsUid;
  };
  logs = {
    type = "victoriametrics-logs-datasource";
    uid = logsUid;
  };

  # 24 列のグリッドに左から詰める。
  panel =
    {
      id,
      title,
      x,
      y,
      w ? 12,
      h ? 8,
      type ? "timeseries",
      datasource ? metrics,
      targets,
      unit ? null,
      description ? null,
      options ? { },
    }:
    {
      inherit
        id
        title
        type
        datasource
        targets
        options
        ;
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
    }
    // (if description == null then { } else { inherit description; })
    // (if unit == null then { } else { fieldConfig.defaults.unit = unit; });

  promql = expr: legend: {
    datasource = metrics;
    inherit expr;
    legendFormat = legend;
    refId = legend;
  };

  logsql = expr: queryType: {
    datasource = logs;
    inherit expr queryType;
    refId = "A";
  };

  row = id: title: y: {
    inherit id title;
    type = "row";
    collapsed = false;
    gridPos = {
      x = 0;
      inherit y;
      w = 24;
      h = 1;
    };
    panels = [ ];
  };
in
{
  uid = "glanty";
  title = "glanty";
  timezone = "browser";
  schemaVersion = 39;
  refresh = "1m";
  time = {
    from = "now-24h";
    to = "now";
  };
  panels = [
    (row 100 "orangepi5" 0)
    (panel {
      id = 1;
      title = "空きメモリ / スワップ使用量";
      x = 0;
      y = 1;
      unit = "bytes";
      targets = [
        (promql "node_memory_MemAvailable_bytes{host=\"orangepi5\"}" "available")
        (promql "node_memory_SwapTotal_bytes{host=\"orangepi5\"} - node_memory_SwapFree_bytes{host=\"orangepi5\"}" "swap used")
      ];
    })
    (panel {
      id = 2;
      title = "PSI (止まっていた時間の割合)";
      description = "io full が高いのに CPU が空いているなら、eMMC の読み書き待ち。";
      x = 12;
      y = 1;
      unit = "percentunit";
      targets = [
        (promql "rate(node_pressure_io_stalled_seconds_total{host=\"orangepi5\"}[5m])" "io full")
        (promql "rate(node_pressure_io_waiting_seconds_total{host=\"orangepi5\"}[5m])" "io some")
        (promql "rate(node_pressure_memory_waiting_seconds_total{host=\"orangepi5\"}[5m])" "memory some")
      ];
    })
    (panel {
      id = 3;
      title = "ディスク読み込み (eMMC)";
      x = 0;
      y = 9;
      unit = "Bps";
      targets = [
        (promql "sum(rate(node_disk_read_bytes_total{host=\"orangepi5\",device=~\"mmcblk.*\"}[5m]))" "read")
        (promql "sum(rate(node_disk_written_bytes_total{host=\"orangepi5\",device=~\"mmcblk.*\"}[5m]))" "write")
      ];
    })
    (panel {
      id = 4;
      title = "負荷 / 温度";
      x = 12;
      y = 9;
      targets = [
        (promql "node_load1{host=\"orangepi5\"}" "load1")
        (promql "max(node_thermal_zone_temp{host=\"orangepi5\"})" "max temp ℃")
      ];
    })

    (row 101 "glanty-telegram (BEAM)" 17)
    (panel {
      id = 5;
      title = "BEAM のメモリ";
      x = 0;
      y = 18;
      unit = "bytes";
      targets = [
        (promql "erlang_vm_memory_bytes{kind=~\"total|processes|binary|ets|code\"}" "{{kind}}")
      ];
    })
    (panel {
      id = 6;
      title = "メモリの多いプロセス";
      description = "会話の長い keeper (glanty_agent@keeper:keep) はここに出る。";
      x = 12;
      y = 18;
      unit = "bytes";
      targets = [ (promql "erlang_vm_top_process_memory_bytes" "{{process}}") ];
    })
    (panel {
      id = 7;
      title = "プロセス数 / run queue";
      x = 0;
      y = 26;
      targets = [
        (promql "erlang_vm_process_count" "processes")
        (promql "erlang_vm_run_queue" "run queue")
      ];
    })
    (panel {
      id = 8;
      title = "会話履歴の読み込み";
      description = "file は会話ファイルを読んでパースした回、cache は keeper が持っていた分を使った回。";
      x = 12;
      y = 26;
      targets = [
        (promql "sum by (from) (increase(glanty_history_reads_total[1h]))" "{{from}} / h")
        (promql "rate(glanty_history_load_seconds_sum[1h]) / rate(glanty_history_load_seconds_count[1h])" "load seconds (avg)")
      ];
    })

    (row 102 "glanty のターン" 34)
    (panel {
      id = 9;
      title = "ターンの終わり方 (1 時間ごと)";
      x = 0;
      y = 35;
      targets = [ (promql "sum by (stop) (increase(glanty_turns_total[1h]))" "{{stop}}") ];
    })
    (panel {
      id = 10;
      title = "モデル呼び出し";
      x = 12;
      y = 35;
      targets = [
        (promql "sum by (result) (increase(glanty_model_calls_total[1h]))" "{{result}} / h")
        (promql "rate(glanty_model_call_seconds_sum[15m]) / rate(glanty_model_call_seconds_count[15m])" "seconds (avg)")
      ];
    })
    (panel {
      id = 11;
      title = "失敗したツール呼び出し (1 時間ごと)";
      x = 0;
      y = 43;
      targets = [
        (promql "sum by (tool) (increase(glanty_tool_calls_total{result=\"error\"}[1h])) > 0" "{{tool}}")
      ];
    })
    (panel {
      id = 12;
      title = "ツールの平均所要時間";
      x = 12;
      y = 43;
      unit = "s";
      targets = [
        (promql "sum by (tool) (rate(glanty_tool_call_seconds_sum[1h])) / sum by (tool) (rate(glanty_tool_call_seconds_count[1h]))" "{{tool}}")
      ];
    })

    (row 103 "ログ" 51)
    (panel {
      id = 13;
      title = "定期実行の結果 (1 時間ごと)";
      description = "glanty-sched-* と glanty-watch の task_finished イベント。";
      x = 0;
      y = 52;
      datasource = logs;
      targets = [
        (logsql "glanty_event:task_finished | stats by (task, outcome) count() as runs" "statsRange")
      ];
    })
    (panel {
      id = 14;
      title = "glanty のイベント";
      x = 12;
      y = 52;
      type = "logs";
      datasource = logs;
      targets = [
        (logsql "glanty_event:in(turn_finished, tool_failed, model_failed, task_finished) -(glanty_event:turn_finished stop:completed) -(glanty_event:task_finished outcome:nothing_to_report)" "instant")
      ];
    })
    (panel {
      id = 15;
      title = "warning 以上のログ (orangepi5 全体)";
      x = 0;
      y = 60;
      w = 24;
      h = 10;
      type = "logs";
      datasource = logs;
      targets = [ (logsql "host:orangepi5 priority:~\"^[0-4]$\"" "instant") ];
    })
  ];
}
