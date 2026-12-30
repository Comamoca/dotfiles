{
  lib,
  python3Packages,
}:

# browser-use (https://github.com/browser-use/browser-use) — LLM エージェントにブラウザを
# 操作させる Python ライブラリ兼 CLI (`browser-use`)。nixpkgs に無いので PyPI の wheel から組む。
#
# 上流は依存を == で固定しているが、nixpkgs にある依存 (pydantic-ai-slim, google-genai,
# mcp, websockets など) は nixpkgs 側のものを使い、pythonRelaxDeps でバージョン固定を外す。
# nixpkgs に無い browser-harness / cdp-use / fetch-use / uuid7 だけ PyPI の wheel を固定する
# (いずれも pure Python の py3-none-any なのでアーキテクチャに依存しない)。
#
# 更新するときは PyPI の browser-use の requires_dist を見て、ここに無い依存が増えていないか確認する。
let
  py = python3Packages;

  wheel =
    {
      pname,
      version,
      hash,
      dist ? "py3",
      dependencies ? [ ],
      imports ? [ (builtins.replaceStrings [ "-" ] [ "_" ] pname) ],
    }:
    py.buildPythonPackage {
      inherit pname version dependencies;
      format = "wheel";
      src = py.fetchPypi {
        inherit version hash dist;
        pname = builtins.replaceStrings [ "-" ] [ "_" ] pname;
        format = "wheel";
        python = dist;
      };
      # 上流の == 固定 (websockets==15.0.1 など) を外し、nixpkgs のバージョンを使う。
      pythonRelaxDeps = true;
      pythonImportsCheck = imports;
    };

  uuid7 = wheel {
    pname = "uuid7";
    version = "0.1.0";
    dist = "py2.py3";
    imports = [ "uuid_extensions" ];
    hash = "sha256-XiWbtjyMtK3tWSf/QbREqA0McSTooM7Xz0TvofXMz2E=";
  };

  cdp-use = wheel {
    pname = "cdp-use";
    version = "1.4.5";
    hash = "sha256-j44kNeOiDkAJ0pdBRBks88Ey9sKXEzjhVhmIFNm5Hss=";
    dependencies = with py; [
      httpx
      typing-extensions
      websockets
    ];
  };

  fetch-use = wheel {
    pname = "fetch-use";
    version = "0.4.0";
    hash = "sha256-t4hfKQfnkgNz+nXc2wCv1uYDolqe4hUaoogfVGXhosA=";
  };

  browser-harness = wheel {
    pname = "browser-harness";
    version = "0.1.13";
    hash = "sha256-JJFFnkv8Duiuoi3GxGgPwPeRt7pVNEYyPFDSiDRJ12k=";
    dependencies = [
      cdp-use
      fetch-use
      py.pillow
      py.websockets
    ];
  };
in
py.buildPythonApplication rec {
  pname = "browser-use";
  version = "1.0.6";
  format = "wheel";

  src = py.fetchPypi {
    pname = "browser_use";
    inherit version;
    format = "wheel";
    dist = "py3";
    python = "py3";
    hash = "sha256-qIPq+tAfrgkSZLRsk6Qwc+MKmJ4DMsXglV/49XW/4XM=";
  };

  # 上流の == 固定を外し、nixpkgs のバージョンで動かす。
  pythonRelaxDeps = true;

  dependencies =
    with py;
    [
      browser-harness
      genai-prices
      google-genai
      idna
      mcp
      pillow
      pydantic
      pydantic-ai-slim
      python-dotenv
      uuid7
      # pydantic-ai-slim[anthropic,google,openai] の extra。
      anthropic
      openai
    ]
    ++ lib.concatMap (e: pydantic-ai-slim.optional-dependencies.${e} or [ ]) [
      "anthropic"
      "google"
      "openai"
    ];

  # CLI は daemon を `sys.executable -m browser_harness.daemon` で別プロセスとして起動する。
  # Nix のラッパーは sys.path をスクリプト内でしか足さないので、子プロセスの素の
  # python から browser_harness が見えない。PYTHONPATH で依存を明示する。
  makeWrapperArgs = [
    "--prefix"
    "PYTHONPATH"
    ":"
    "${py.makePythonPath dependencies}:${placeholder "out"}/${py.python.sitePackages}"
  ];

  pythonImportsCheck = [ "browser_use" ];

  meta = {
    description = "Make websites accessible for AI agents";
    homepage = "https://github.com/browser-use/browser-use";
    license = lib.licenses.mit;
    mainProgram = "browser-use";
  };
}
