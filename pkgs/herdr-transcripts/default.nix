{ pkgs, src }:
let
  version = (builtins.fromTOML (builtins.readFile "${src}/herdr-plugin.toml")).version;

  # herdr はサーバープロセスの PATH でプラグインを起動する。サーバーが
  # python3 / fzf の入ったプロファイルから起動されていない場合でも動くよう、
  # ランチャーの PATH に両方を前置する。エージェント CLIs (claude, codex 等) は
  # 呼び出し元の PATH をそのまま使うので、ここでは上書きしない。
  runtimePath = pkgs.lib.makeBinPath [
    pkgs.python3
    pkgs.fzf
  ];
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "herdr-transcripts";
  inherit version src;

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/herdr-transcripts
    cp transcripts transcripts.py herdr-plugin.toml README.md LICENSE \
      $out/share/herdr-transcripts/

    # herdr の外からも `transcripts list` などを試せるようにする。
    # ランチャーは symlink を解決して自分のディレクトリを探す。
    mkdir -p $out/bin
    ln -s $out/share/herdr-transcripts/transcripts $out/bin/transcripts

    substituteInPlace $out/share/herdr-transcripts/transcripts \
      --replace-fail 'set -euo pipefail' 'set -euo pipefail; export PATH="${runtimePath}:$PATH"'

    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Search coding-agent session transcripts with fzf and resume them in Herdr";
    homepage = "https://github.com/hxreborn/herdr-transcripts";
    license = licenses.gpl3Plus;
    mainProgram = "transcripts";
    platforms = platforms.unix;
  };
}
