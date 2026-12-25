# comabook 自身のサービス (system と coma の user の systemd ユニット) のダッシュボード。
# comabook/observability.nix が Grafana に配る。メトリクスは comabook/unit-metrics.sh が書き、
# ログは comabook の fluent-bit が VictoriaLogs に送る。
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
      description ? null,
      fieldConfig ? { },
      options ? { },
      transformations ? [ ],
    }:
    {
      inherit
        id
        title
        type
        datasource
        targets
        options
        transformations
        ;
      fieldConfig = {
        defaults = { };
        overrides = [ ];
      }
      // fieldConfig;
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
    }
    // (if description == null then { } else { inherit description; });

  defaults = d: { defaults = d; };

  # 範囲クエリ (グラフ用)。
  promql = expr: legend: {
    datasource = metrics;
    inherit expr;
    legendFormat = legend;
    refId = legend;
  };

  # 表に出す instant クエリ。
  table = refId: expr: {
    datasource = metrics;
    inherit expr refId;
    instant = true;
    range = false;
    format = "table";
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

  threshold = color: value: { inherit color value; };

  # systemd_unit_state の値 (unit-metrics.sh) を名前と色にする。
  stateMappings = [
    {
      type = "value";
      options = {
        "1" = {
          text = "active";
          color = "green";
          index = 0;
        };
        "0.5" = {
          text = "遷移中";
          color = "yellow";
          index = 1;
        };
        "0" = {
          text = "inactive";
          color = "text";
          index = 2;
        };
        "-1" = {
          text = "failed";
          color = "red";
          index = 3;
        };
      };
    }
  ];

  # 表の 1 行 = 1 ユニット。クエリごとの表を id で横に繋ぎ、要る列だけ残す。
  joinById = keep: rename: [
    {
      id = "joinByField";
      options = {
        byField = "id";
        mode = "outer";
      };
    }
    {
      id = "filterFieldsByName";
      options.include.pattern = "^(${builtins.concatStringsSep "|" keep})$";
    }
    {
      id = "organize";
      options = {
        indexByName = builtins.listToAttrs (
          builtins.genList (i: {
            name = builtins.elemAt keep i;
            value = i;
          }) (builtins.length keep)
        );
        renameByName = rename;
      };
    }
  ];

  running = ''active_state=~"active|activating|deactivating|reloading"'';
in
{
  uid = "comabook-services";
  title = "comabook のサービス";
  timezone = "browser";
  schemaVersion = 39;
  refresh = "30s";
  time = {
    from = "now-24h";
    to = "now";
  };
  panels = [
    (row 100 "いま" 0)
    (panel {
      id = 1;
      title = "失敗中のユニット";
      type = "stat";
      x = 0;
      y = 1;
      w = 6;
      h = 4;
      targets = [ (table "A" "count(systemd_unit_state == -1) or vector(0)") ];
      fieldConfig = defaults {
        thresholds = {
          mode = "absolute";
          steps = [
            (threshold "green" null)
            (threshold "red" 1)
          ];
        };
      };
      options.colorMode = "background";
    })
    (panel {
      id = 2;
      title = "動いているサービス";
      description = "active (running / exited) のサービス。system と user の合計。";
      type = "stat";
      x = 6;
      y = 1;
      w = 6;
      h = 4;
      targets = [
        (table "A" ''count(systemd_unit_state{scope="system"} == 1)'')
        (table "B" ''count(systemd_unit_state{scope="user"} == 1)'')
      ];
      fieldConfig = defaults { displayName = "\${__field.refId}"; } // {
        overrides = [
          {
            matcher = {
              id = "byFrameRefID";
              options = "A";
            };
            properties = [
              {
                id = "displayName";
                value = "system";
              }
            ];
          }
          {
            matcher = {
              id = "byFrameRefID";
              options = "B";
            };
            properties = [
              {
                id = "displayName";
                value = "user";
              }
            ];
          }
        ];
      };
    })
    (panel {
      id = 3;
      title = "再起動 (24 時間)";
      description = "Restart= で自動的に起動し直した回数の合計。";
      type = "stat";
      x = 12;
      y = 1;
      w = 6;
      h = 4;
      targets = [ (table "A" "sum(increase(systemd_unit_restarts_total[24h])) or vector(0)") ];
      fieldConfig = defaults {
        thresholds = {
          mode = "absolute";
          steps = [
            (threshold "green" null)
            (threshold "orange" 1)
          ];
        };
      };
    })
    (panel {
      id = 4;
      title = "データの鮮度";
      description = "unit-metrics.service が最後に書いてからの秒数。60 秒を超えたら止まっている。";
      type = "stat";
      x = 18;
      y = 1;
      w = 6;
      h = 4;
      targets = [ (table "A" "time() - max(unit_metrics_last_run_timestamp_seconds)") ];
      fieldConfig = defaults {
        unit = "s";
        thresholds = {
          mode = "absolute";
          steps = [
            (threshold "green" null)
            (threshold "red" 60)
          ];
        };
      };
    })
    (panel {
      id = 5;
      title = "失敗中のユニット";
      description = "直すには journalctl [--user] -u <name> で理由を見る。下の「ログ」にも出る。";
      type = "table";
      x = 0;
      y = 5;
      w = 24;
      h = 5;
      targets = [ (table "A" ''systemd_unit_info{active_state="failed"}'') ];
      transformations = [
        {
          id = "filterFieldsByName";
          options.include.pattern = "^(scope|name|result|description)$";
        }
        {
          id = "organize";
          options.indexByName = {
            scope = 0;
            name = 1;
            result = 2;
            description = 3;
          };
        }
      ];
      options.footer.show = false;
    })
    (panel {
      id = 6;
      title = "動いているサービス";
      description = "列見出しを押すと並べ替えられる。CPU は 1 = 1 コアを使い切っている。";
      type = "table";
      x = 0;
      y = 10;
      w = 24;
      h = 14;
      targets = [
        (table "A" "max by (id, sub_state, description) (systemd_unit_info{${running}})")
        (table "B" "max by (id) (time() - systemd_unit_start_time_seconds)")
        (table "C" "max by (id) (systemd_unit_memory_bytes)")
        (table "D" "max by (id) (rate(systemd_unit_cpu_seconds_total[5m]))")
        (table "E" "max by (id) (systemd_unit_restarts_total)")
      ];
      # A に無い (= 動いていない) ユニットの行は落とす。
      transformations =
        joinById
          [
            "id"
            "sub_state"
            "Value #B"
            "Value #C"
            "Value #D"
            "Value #E"
            "description"
          ]
          {
            id = "ユニット";
            sub_state = "状態";
            "Value #B" = "稼働時間";
            "Value #C" = "メモリ";
            "Value #D" = "CPU";
            "Value #E" = "再起動";
            description = "説明";
          }
        ++ [
          {
            id = "filterByValue";
            options = {
              type = "include";
              match = "all";
              filters = [
                {
                  fieldName = "状態";
                  config.id = "isNotNull";
                }
              ];
            };
          }
        ];
      options = {
        footer.show = false;
        sortBy = [
          {
            displayName = "メモリ";
            desc = true;
          }
        ];
      };
      fieldConfig = {
        defaults = { };
        overrides = [
          {
            matcher = {
              id = "byName";
              options = "稼働時間";
            };
            properties = [
              {
                id = "unit";
                value = "s";
              }
            ];
          }
          {
            matcher = {
              id = "byName";
              options = "メモリ";
            };
            properties = [
              {
                id = "unit";
                value = "bytes";
              }
            ];
          }
          {
            matcher = {
              id = "byName";
              options = "CPU";
            };
            properties = [
              {
                id = "decimals";
                value = 3;
              }
            ];
          }
          {
            matcher = {
              id = "byName";
              options = "再起動";
            };
            properties = [
              {
                id = "custom.cellOptions";
                value.type = "color-text";
              }
              {
                id = "thresholds";
                value = {
                  mode = "absolute";
                  steps = [
                    (threshold "text" null)
                    (threshold "orange" 1)
                  ];
                };
              }
            ];
          }
        ];
      };
    })

    (row 101 "移り変わり" 24)
    (panel {
      id = 7;
      title = "状態が変わったユニット";
      description = "表示している期間に状態が変わったか、いま failed のユニットだけを出す。oneshot や timer から起動されるサービスはここに並ぶ。";
      type = "state-timeline";
      x = 0;
      y = 25;
      w = 24;
      h = 12;
      targets = [
        (promql "systemd_unit_state and on (id) ((changes(systemd_unit_state[$__range] @ end()) > 0) or (systemd_unit_state @ end() == -1))" "{{id}}")
      ];
      fieldConfig = defaults {
        mappings = stateMappings;
        color.mode = "fixed";
      };
      options = {
        showValue = "never";
        mergeValues = true;
        rowHeight = 0.8;
      };
    })
    (panel {
      id = 8;
      title = "メモリ (多い 10 個)";
      x = 0;
      y = 37;
      targets = [ (promql "topk_max(10, systemd_unit_memory_bytes)" "{{id}}") ];
      fieldConfig = defaults { unit = "bytes"; };
    })
    (panel {
      id = 9;
      title = "CPU (多い 10 個)";
      description = "1 = 1 コアを使い切っている。";
      x = 12;
      y = 37;
      targets = [ (promql "topk_max(10, rate(systemd_unit_cpu_seconds_total[5m]))" "{{id}}") ];
    })
    (panel {
      id = 10;
      title = "再起動 (1 時間ごと)";
      type = "barchart";
      x = 0;
      y = 45;
      targets = [ (promql "sum by (id) (increase(systemd_unit_restarts_total[1h])) > 0" "{{id}}") ];
    })
    (panel {
      id = 11;
      title = "ホスト: CPU / メモリ";
      x = 12;
      y = 45;
      targets = [
        (promql ''1 - avg(rate(node_cpu_seconds_total{host="comabook",mode="idle"}[5m]))'' "CPU 使用率")
        (promql ''1 - node_memory_MemAvailable_bytes{host="comabook"} / node_memory_MemTotal_bytes{host="comabook"}'' "メモリ使用率")
      ];
      fieldConfig = defaults {
        unit = "percentunit";
        max = 1;
        min = 0;
      };
    })

    (row 102 "ログ (warning 以上)" 53)
    (panel {
      id = 12;
      title = "ユニットごとの件数 (1 時間ごと)";
      x = 0;
      y = 54;
      w = 24;
      datasource = logs;
      targets = [
        (logsql "host:comabook | stats by (systemd_unit, systemd_user_unit, syslog_identifier) count() as lines" "statsRange")
      ];
    })
    (panel {
      id = 13;
      title = "warning 以上のログ (comabook 全体)";
      x = 0;
      y = 62;
      w = 24;
      h = 12;
      type = "logs";
      datasource = logs;
      targets = [ (logsql "host:comabook" "instant") ];
    })
  ];
}
