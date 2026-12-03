{
  lib,
  stdenvNoCC,
  makeWrapper,
  python3,
  shfmt,
}:

stdenvNoCC.mkDerivation {
  pname = "op-parsing-hook";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./generate_grammar.py
      ./op-grammar.json
      ./op_parsing_hook.py
      ./test
    ];
  };

  nativeBuildInputs = [
    makeWrapper
    python3
    shfmt
  ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib/op-parsing-hook" "$out/bin"
    cp "$src/op_parsing_hook.py" "$src/generate_grammar.py" "$src/op-grammar.json" \
      "$out/lib/op-parsing-hook/"

    makeWrapper "${lib.getExe python3}" "$out/bin/op-parsing-hook" \
      --add-flags "$out/lib/op-parsing-hook/op_parsing_hook.py" \
      --prefix PATH : "${lib.makeBinPath [ shfmt ]}"

    makeWrapper "${lib.getExe python3}" "$out/bin/op-grammar-gen" \
      --add-flags "$out/lib/op-parsing-hook/generate_grammar.py"
    runHook postInstall
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -I -m unittest discover -s "$src/test" -p 'test_*.py'
    runHook postCheck
  '';

  meta = {
    description = "PreToolUse hook that parses Bash commands with shfmt and blocks secret-printing op calls";
    platforms = lib.platforms.unix;
    mainProgram = "op-parsing-hook";
  };
}
