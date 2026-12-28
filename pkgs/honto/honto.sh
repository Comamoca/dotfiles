# honto を Wine で起動する。HONTO_* は package.nix の runtimeEnv が渡す。
#
#   honto            起動 (初回は prefix の準備から)
#   honto URL        dnphntapp:// の URL を渡す
#   honto --setup    prefix の準備だけして終わる

data_dir=${HONTO_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/honto}
export WINEPREFIX=$data_dir/prefix
export WINEARCH=win64
export WINEDEBUG=${WINEDEBUG:--all}
# ~/.local/share/applications などに Wine の関連付けを書き出させない
export WINEDLLOVERRIDES="winemenubuilder.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
# アプリは日本語の Windows を前提にしている
export LANG=ja_JP.UTF-8
unset LC_ALL

# 準備が最後まで終わった prefix にだけ置く。中身は Wine の版。
marker=$data_dir/prefix-ready

notify() {
  echo "honto: $1" >&2
  notify-send --app-name=honto --icon=honto honto "$1" 2>/dev/null || true
}

create_prefix() {
  # marker が無い prefix は準備の途中で止まったものなので作り直す。marker だけが
  # 消えた場合に備えて、アプリのデータが入っているものは消さずに退避する。
  local data has_data=
  for data in "$WINEPREFIX"/drive_c/users/*/AppData/Local/DNP; do
    [[ ! -e $data ]] || has_data=1
  done
  if [[ -n $has_data ]]; then
    mv -- "$WINEPREFIX" "$WINEPREFIX.bak-$(date +%Y%m%d%H%M%S)" || return 1
  else
    rm -rf -- "$WINEPREFIX"
  fi

  local cache
  cache=$(mktemp -d)
  mkdir "$cache/dotnet40" "$cache/dotnet48"
  ln -s "$HONTO_DOTNET40" "$cache/dotnet40/dotNetFx40_Full_x86_x64.exe"
  ln -s "$HONTO_DOTNET48" "$cache/dotnet48/ndp48-x86-x64-allos-enu.exe"

  # dotnet48 は prefix を Windows 7 に設定するので、最後に戻す
  # 呼び出し側の if の中では set -e が無効なので、失敗を自分で返す
  local status=0
  # winetricks は .NET のインストーラを動かすとき WINEDLLOVERRIDES を上書きする。
  # アプリ一覧への書き出しを止める指定が消えないよう、レジストリにも入れておく
  wine reg add 'HKCU\Software\Wine\DllOverrides' /v winemenubuilder.exe /d "" /f || status=$?
  [[ $status != 0 ]] || W_CACHE=$cache winetricks -q -f dotnet48 win10 || status=$?
  wineserver -w
  rm -rf -- "$cache"
  return "$status"
}

prepare() {
  if [[ ! -e $marker ]]; then
    notify "初回の準備をしています (.NET Framework の導入に 5 分ほどかかります)"
    if ! create_prefix >"$data_dir/setup.log" 2>&1; then
      notify "準備に失敗しました。$data_dir/setup.log を確認してください"
      exit 1
    fi
    echo "$HONTO_WINE_VERSION" >"$marker"
    notify "準備が終わりました"
  elif [[ $(<"$marker") != "$HONTO_WINE_VERSION" ]]; then
    # ストアのファイルは更新時刻が固定なので、Wine は自分で更新に気付けない
    # wine.inf は system32 の DLL をフルパスで登録する。本物の mscoree が読まれると
    # エラーダイアログで止まるので、フルパス指定にも効く * 付きで外す
    WINEDLLOVERRIDES="$WINEDLLOVERRIDES;mscoree,*mscoree=d" wineboot -u
    wineserver -w
    echo "$HONTO_WINE_VERSION" >"$marker"
  fi

  ln -sfnT "$HONTO_APP" "$WINEPREFIX/drive_c/Program Files (x86)/honto"

  local -a fonts
  IFS=: read -ra fonts <<<"$HONTO_FONTS"
  ln -sf -t "$WINEPREFIX/drive_c/windows/Fonts" "${fonts[@]}"

  wine regedit /S "$HONTO_REGISTRY"
}

mkdir -p "$data_dir"
exec 9>"$data_dir/lock"
flock 9
# 残り続ける wineserver にロックを引き継がせない
prepare 9>&-
exec 9>&-

if [[ ${1-} == --setup ]]; then
  exit 0
fi

exec wine 'C:\Program Files (x86)\honto\Bookshelf.exe' "$@"
