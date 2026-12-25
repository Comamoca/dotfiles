# 上流 ShojiWM の nix/package.nix をそのまま使い、グラフィックタブレット
# (zwp_tablet_v2) 対応のパッチだけを足す。
#
# 上流の input.rs は TabletTool* の入力イベントを `_ => {}` で捨てているため、
# Wacom などのペンが一切反応しない（AGENTS.md の ShojiWM セクション参照）。
# パッチは上流に取り込まれたら消す。
{
  lib,
  pkgs,
  inputs,
  libgbm ? pkgs.libgbm or pkgs.mesa,
  xwayland ? pkgs.xwayland or (pkgs.xorg.xwayland or null),
  xwaylandSatellite ? null,
}:
(pkgs.callPackage "${inputs.shojiwm}/nix/package.nix" {
  inherit libgbm xwayland xwaylandSatellite;
}).overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./tablet-input.patch ];
})
