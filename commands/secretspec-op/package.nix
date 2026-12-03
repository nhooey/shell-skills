{
  lib,
  stdenvNoCC,
  bats,
  coreutils,
  gnused,
  ps,
  realOp ? null,
}:

let
  realOpBin = if realOp == null then "" else "${realOp}/bin/op";
  runtimePath = lib.makeBinPath [
    coreutils
    gnused
    ps
  ];
in
stdenvNoCC.mkDerivation {
  pname = "secretspec-op";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./secretspec-op.sh
      ./test
    ];
  };

  nativeInstallCheckInputs = [
    bats
  ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    substitute "$src/secretspec-op.sh" "$out/bin/secretspec-op" \
      --replace-fail '@realOp@' ${lib.escapeShellArg realOpBin} \
      --replace-fail '@runtimePath@' ${lib.escapeShellArg runtimePath}
    chmod u+x,go+rx "$out/bin/secretspec-op"
    ln -s secretspec-op "$out/bin/op"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    SECRETSPEC_OP_BIN_DIR="$out/bin" bats --print-output-on-failure "$src/test/secretspec-op.bats"
    runHook postInstallCheck
  '';

  meta = {
    description = "1Password CLI wrapper that refuses calls outside SecretSpec";
    platforms = lib.platforms.unix;
    mainProgram = "secretspec-op";
  };
}
