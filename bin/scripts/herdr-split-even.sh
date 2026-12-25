#!/usr/bin/env bash
# フォーカス中のペインを左右に分割し、同じ並びの列幅を均等に揃える。
# herdr の split_vertical は対象ペインを半分にするだけなので、
# 3 列以上になると幅が 1/2, 1/4, 1/4 のように偏る。
# config/herdr/config.toml の [[keys.command]] から呼ばれる。
set -euo pipefail

SOCKET="${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock}"

request() {
  nc -U -N "$SOCKET" <<<"$1"
}

# HERDR_ACTIVE_* はキーバインドから起動されたときに herdr が渡す。
# target_pane_id が null ならフォーカス中のペインが分割される。
NEW_PANE=$(request "$(jq -nc '{id: "split", method: "pane.split", params: {
  direction: "right", focus: true,
  target_pane_id: env.HERDR_ACTIVE_PANE_ID, cwd: env.HERDR_ACTIVE_PANE_CWD}}')" |
  jq -er '.result.pane.pane_id')

LAYOUT=$(request "$(jq -nc --arg p "$NEW_PANE" \
  '{id: "export", method: "layout.export", params: {pane_id: $p}}')")

# 新しいペインを含む、左右分割だけが連続する部分木を対象にする。
# 上下分割は 1 列として数え、その内側や外側の比率は変えない。
# path は root からの経路で、false が first、true が second。
jq -c --arg p "$NEW_PANE" '
  def has_pane: [.. | objects | select(.pane_id? == $p)] | length > 0;
  def is_row: .type == "split" and .direction == "right";
  def columns: if is_row then (.first | columns) + (.second | columns) else 1 end;
  def ratios($path):
    if is_row then
      {path: $path, ratio: ((.first | columns) / columns)},
      (.first | ratios($path + [false])),
      (.second | ratios($path + [true]))
    else empty end;
  # 新しいペインに至る経路上で、最後に上下分割を抜けた直後の行
  def row($path; $start):
    (if is_row then ($start // {node: ., path: $path}) else null end) as $s
    | if .type == "pane" then $start
      elif (.first | has_pane) then .first | row($path + [false]; $s)
      else .second | row($path + [true]; $s)
      end;
  .result.layout.root
  | row([]; null)
  | .path as $path
  | .node
  | ratios($path)
  | {id: "ratio", method: "layout.set_split_ratio",
     params: {pane_id: $p, path: .path, ratio: .ratio}}
' <<<"$LAYOUT" |
  while IFS= read -r req; do
    request "$req" | jq -e 'has("error") | not' >/dev/null
  done
