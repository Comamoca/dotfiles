{ pkgs }:
with pkgs;
[
  # System packages
  acpi
  acpid
  libapparmor
  at
  autoconf-archive
  autotiling
  avahi
  b43-fwcutter
  bison
  bluez
  bluez-tools
  btrfs-progs
  bzip2
  ccache
  cliphist
  cloc
  conky
  coreutils
  cpio
  linuxKernel.packages.linux_zen.cpupower
  cryptsetup
  dmraid
  dnsmasq
  dosfstools
  doxygen
  e2fsprogs
  efibootmgr
  exfatprogs
  f2fs-tools
  ffmpeg
  ffmpegthumbnailer
  file-roller
  # NOTE: 2026/1/14 動かなくなった
  # flashfocus
  font-manager
  gd
  glava
  glow
  gnome-epub-thumbnailer
  gnome-keyring
  gomi
  greetd
  tuigreet
  grim
  gvfs
  helix
  himalaya
  inetutils
  jfsutils
  less
  lvm2
  man-db
  man-pages
  mediainfo
  p7zip
  pass
  patch
  polkit_gnome
  poweralertd
  re2c
  rlwrap
  rofi-power-menu
  rsync
  slurp
  swaybg
  # swaynotificationcenter: 通知は DMS が担う。入っていると DMS が落ちた瞬間に
  # D-Bus 起動で org.freedesktop.Notifications を奪うので入れない。
  swaylock
  squashfsTools
  texinfo
  usbutils
  vhs
  wev
  (wf-recorder.override { ffmpeg_8 = ffmpeg_7; })
  which
  wireless-regdb
  wl-clipboard
  wl-clip-persist
  wlay
  wlsunset
  wofi
  fuzzel
  wpa_supplicant
  xdg-user-dirs
  xremap
  yq
  (callPackage ../pkgs/celld/package.nix { })
]
