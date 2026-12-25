# comabook の systemd サービス (system と coma の user の両方) の状態を、node_exporter の
# textfile collector が読む形式で書き出す。comabook/observability.nix の unit-metrics.service が
# 動かす。使い方: unit-metrics <出力先ディレクトリ> [間隔秒]
#
# 出すメトリクス (どれも scope="system|user", name, id="<scope>:<name>" を持つ):
#   systemd_unit_info{description, active_state, sub_state, result}  常に 1
#   systemd_unit_state             1 active / 0.5 遷移中 / 0 inactive / -1 failed
#   systemd_unit_start_time_seconds  いまの active に入った時刻 (active のときだけ)
#   systemd_unit_restarts_total      Restart= による再起動の回数 (NRestarts)
#   systemd_unit_memory_bytes        cgroup のメモリ (取れるときだけ)
#   systemd_unit_cpu_seconds_total   cgroup の CPU 時間 (取れるときだけ)
#   unit_metrics_last_run_timestamp_seconds  書き出した時刻。止まっていないかを見る。

out_dir=$1
interval=${2:-15}
props=Id,Description,ActiveState,SubState,Result,NRestarts,ActiveEnterTimestamp,MemoryCurrent,CPUUsageNSec

# 1 つの scope の show を、先頭に "Scope=<scope>" を付けて出す。読み込まれていない
# (not-found) ユニットは除く。
show_scope() {
  local scope=$1
  shift
  local units
  mapfile -t units < <(systemctl "$@" list-units --type=service --all --plain --no-legend |
    awk '$2 != "not-found" { print $1 }')
  ((${#units[@]} == 0)) && return
  echo "Scope=$scope"
  echo
  systemctl "$@" show --timestamp=unix -p "$props" -- "${units[@]}"
  echo
}

render() {
  awk -v now="$(date +%s)" '
    function esc(s) {
      gsub(/\\/, "\\\\", s)
      gsub(/"/, "\\\"", s)
      gsub(/\n/, "\\n", s)
      return s
    }
    function add(metric, labels, value) {
      buf[metric] = buf[metric] metric "{" labels "} " value "\n"
    }
    function flush(   l, code) {
      if (u["Id"] == "") return
      l = "scope=\"" scope "\",name=\"" esc(u["Id"]) "\",id=\"" scope ":" esc(u["Id"]) "\""
      add("systemd_unit_info", l ",description=\"" esc(u["Description"]) "\",active_state=\"" u["ActiveState"] "\",sub_state=\"" u["SubState"] "\",result=\"" u["Result"] "\"", 1)
      code = 0
      if (u["ActiveState"] ~ /^(active|reloading|refreshing)$/) code = 1
      else if (u["ActiveState"] ~ /^(activating|deactivating)$/) code = 0.5
      else if (u["ActiveState"] == "failed") code = -1
      add("systemd_unit_state", l, code)
      if (code == 1 && u["ActiveEnterTimestamp"] ~ /^@[0-9]+$/)
        add("systemd_unit_start_time_seconds", l, substr(u["ActiveEnterTimestamp"], 2))
      if (u["NRestarts"] ~ /^[0-9]+$/) add("systemd_unit_restarts_total", l, u["NRestarts"])
      # 取れないときは "[not set]" か 2^64-1 になる。
      if (u["MemoryCurrent"] ~ /^[0-9]+$/ && length(u["MemoryCurrent"]) < 20)
        add("systemd_unit_memory_bytes", l, u["MemoryCurrent"])
      if (u["CPUUsageNSec"] ~ /^[0-9]+$/ && length(u["CPUUsageNSec"]) < 20)
        add("systemd_unit_cpu_seconds_total", l, u["CPUUsageNSec"] / 1e9)
      delete u
    }
    /^$/ { flush(); next }
    {
      k = substr($0, 1, index($0, "=") - 1)
      v = substr($0, index($0, "=") + 1)
      if (k == "Scope") { scope = v; next }
      u[k] = v
    }
    END {
      flush()
      type["systemd_unit_info"] = "gauge"
      type["systemd_unit_state"] = "gauge"
      type["systemd_unit_start_time_seconds"] = "gauge"
      type["systemd_unit_restarts_total"] = "counter"
      type["systemd_unit_memory_bytes"] = "gauge"
      type["systemd_unit_cpu_seconds_total"] = "counter"
      # textfile collector は同じメトリクスの行が連続していることを求めるので、名前ごとにまとめて出す。
      for (m in buf) printf "# TYPE %s %s\n%s", m, type[m], buf[m]
      printf "# TYPE unit_metrics_last_run_timestamp_seconds gauge\nunit_metrics_last_run_timestamp_seconds %s\n", now
    }
  '
}

while true; do
  tmp=$(mktemp "$out_dir/.units.XXXXXX")
  {
    show_scope system || true
    show_scope user --user || true
  } | render >"$tmp"
  # node_exporter は別ユーザーで動くので読めるようにする。rename で置き換え、読みかけを見せない。
  chmod 0644 "$tmp"
  mv "$tmp" "$out_dir/units.prom"
  sleep "$interval"
done
