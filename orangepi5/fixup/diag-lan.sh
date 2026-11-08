#!/usr/bin/env bash
# Orange Pi 5 の LAN 障害を「設定を変えずに」観測するための診断スクリプト。
#
# 使い方: Pi のキーボードから
#     sudo bash /boot/fixup/diag-lan.sh
# として実行し、出力をそのまま貼る。状態を一切変更しない (読み取りのみ)。
#
# 対象: orangepi5/bringup の Phase 1 / Phase 2。
# 前提: NetworkingManager と 従来の fallback (orangepi5-fallback-ip) が
#       同時に eth* を触っている可能性があるため、両方の状態を記録する。
set -u

GATEWAY_GUESS="${GATEWAY_GUESS:-}"

hr() { printf '\n===== %s =====\n' "$1"; }
run() {
  printf '\n$ %s\n' "$*"
  "$@" 2>&1 || printf '(exit %d)\n' "$?"
}
# シェル関数/パイプ用
sh_() {
  printf '\n$ %s\n' "$1"
  bash -c "$1" 2>&1 || printf '(exit %d)\n' "$?"
}

hr "OS / カーネル"
run uname -a
run cat /proc/device-tree/model
sh_ 'cat /etc/os-release | head -3'
sh_ 'readlink -f /run/current-system'

hr "有線 IF の自動検出"
# type=1 (Ethernet) かつ device を持つもの。/sys/class/net の辞書順は
# eth0 が居ないときに eth1 を拾い損ねるので carrier 優先で選ぶ。
IFACES=""
for d in /sys/class/net/*; do
  c=$(basename "$d")
  [ -e "$d/device" ] || continue
  [ "$(cat "$d/type" 2>/dev/null || echo 0)" = "1" ] || continue
  IFACES="$IFACES $c"
done
printf 'ethernet candidates:%s\n' "${IFACES:- none}"
PRIMARY=$(echo "$IFACES" | awk '{for(i=1;i<=NF;i++){p="/sys/class/net/"$i; if((getline l < (p"/carrier"))>0){close(p"/carrier"); if(l==1){print $i; exit}}}}')
[ -z "$PRIMARY" ] && PRIMARY=$(echo "$IFACES" | awk '{print $1}')
printf 'primary: %s\n' "${PRIMARY:-none}"

hr "リンク状態 (sysfs)"
for c in $IFACES; do
  printf '\n-- %s --\n' "$c"
  for f in carrier operstate speed duplex address mtu; do
    printf '  %-10s %s\n' "$f" "$(cat "/sys/class/net/$c/$f" 2>/dev/null || echo n/a)"
  done
  printf '  driver     %s\n' "$(basename "$(readlink -f "/sys/class/net/$c/device/driver" 2>/dev/null)" 2>/dev/null || echo n/a)"
  printf '  of_node    %s\n' "$(readlink -f "/sys/class/net/$c/device/of_node" 2>/dev/null || echo n/a)"
done

hr "ip -br link / addr"
run ip -br link
run ip -br addr
run ip -4 addr show
run ip -4 route
run ip -6 route

hr "NetworkManager"
run systemctl is-active NetworkManager
run systemctl is-enabled NetworkManager
run systemctl --no-pager --full status NetworkManager
sh_ 'nmcli device status'
sh_ 'nmcli general status'
sh_ 'nmcli connection show'
sh_ 'nmcli -f GENERAL.DEVICE,GENERAL.STATE,GENERAL.CONNECTION,IP4.ADDRESS,IP4.GATEWAY device show 2>/dev/null | head -80'

hr "systemd-networkd / dhcpcd / fallback サービス"
run systemctl is-active systemd-networkd
run systemctl is-active dhcpcd
run systemctl list-units --no-pager --all --type=service | grep -Ei 'network|dhcp|orangepi' || true
sh_ 'systemctl --no-pager --full status orangepi5-fallback-ip.service 2>&1 | head -40'
sh_ 'journalctl -b --no-pager -u orangepi5-fallback-ip.service 2>&1 | tail -40'

hr "IP 設定の競合候補 (NetworkManager と ip コマンド両方)"
for c in $IFACES; do
  sh_ "nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status | grep -E '^$c:' || echo '($c: NM に無い)'"
  sh_ "ip addr show dev $c"
done

hr "ethtool"
for c in $IFACES; do
  sh_ "ethtool $c 2>&1 | head -40"
  sh_ "ethtool -i $c 2>&1"
  sh_ "ethtool -S $c 2>&1 | head -30"
done

hr "MDIO / PHY"
sh_ 'ls -d /sys/class/mdio_bus/* 2>/dev/null || echo "(no mdio_bus)"'
for d in /sys/class/mdio_bus/*/*; do
  [ -d "$d" ] || continue
  case "$(basename "$d")" in *:*|*.*|power|uevent|subsystem) continue ;; esac
  printf '%s phy_id=%s driver=%s\n' "$d" \
    "$(cat "$d/phy_id" 2>/dev/null || echo n/a)" \
    "$(basename "$(readlink -f "$d/driver" 2>/dev/null)" 2>/dev/null || echo none)"
done
sh_ 'cat /sys/kernel/debug/gpio 2>/dev/null | grep -iE "phy|reset|gpio3" | head -20 || echo "(debugfs 不可 or gpio ラベル無し)"'

hr "モジュール"
sh_ 'grep -E "stmmac|dwmac|phylib|motorcomm|realtek|mdio|crc" /proc/modules || echo "(該当なし)"'
sh_ 'lsmod 2>/dev/null | grep -E "stmmac|dwmac|phylib|motorcomm|realtek|mdio" || true'

hr "ARP / 近隣"
for c in $IFACES; do
  sh_ "ip neigh show dev $c"
done

hr "dmesg: ネットワーク関連"
sh_ 'dmesg | grep -iE "eth|stmmac|dwmac|gmac|fec|phy|mdio|link|carrier|firmware" | tail -60'
sh_ 'dmesg | grep -iE "fe1c0000|gmac1" | tail -30'

hr "journal エラー"
sh_ 'journalctl -b --no-pager -p 3 | tail -40'
sh_ 'journalctl -b --no-pager | grep -iE "dhcp|eth[0-9]|stmmac|link (up|down)" | tail -60'

hr "サービス稼働"
for s in sshd tailscaled NetworkManager; do
  printf '  %-15s %s\n' "$s" "$(systemctl is-active "$s" 2>/dev/null)"
done
sh_ 'ss -lntp 2>/dev/null | head -20 || ss -lnt | head -20'

hr "Tailscale"
sh_ 'tailscale status 2>&1 | head -20'
sh_ 'tailscale ip -4 2>&1'

hr "時刻 (TLS/鍵交換の失敗を疑う)"
run date --iso-8601=seconds

if [ -n "$PRIMARY" ]; then
  hr "疎通 (Phase 2) -- $PRIMARY"
  GW="$GATEWAY_GUESS"
  if [ -z "$GW" ]; then
    GW=$(ip -4 route show default dev "$PRIMARY" 2>/dev/null | awk '{print $3; exit}')
  fi
  if [ -z "$GW" ]; then
    # DHCP が出したリースから推測する
    GW=$(sh_ "nmcli -t -f IP4.GATEWAY device show $PRIMARY 2>/dev/null" | tail -1 | cut -d= -f2)
  fi
  printf 'gateway candidate: %s\n' "${GW:-unknown}"
  if [ -n "$GW" ]; then
    run ping -c 3 -W 2 -I "$PRIMARY" "$GW"
    run arping -c 3 -I "$PRIMARY" "$GW"
  fi
  run ping -c 3 -W 2 -I "$PRIMARY" 1.1.1.1
  run ping -c 3 -W 2 1.1.1.1
  sh_ 'getent ahostsv4 example.com | head -5'
  sh_ 'ip route get 1.1.1.1'
fi

hr "完了"
echo 'この出力をそのまま貼ってください。状態は一切変更していません。'
