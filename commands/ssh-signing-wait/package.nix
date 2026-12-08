{
  lib,
  stdenvNoCC,
  bats,
  coreutils,
  gawk,
  gnugrep,
  gnused,
  shellcheck,
  terminal-notifier,
  realSsh ? null,
}:

let
  realSshBin = if realSsh == null then "" else "${realSsh}/bin/ssh";
  runtimePath = lib.makeBinPath [
    coreutils
    gawk
    gnugrep
    gnused
    terminal-notifier
  ];
in
stdenvNoCC.mkDerivation {
  pname = "ssh-signing-wait";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./lib
      ./ssh-signing-wait.sh
      ./test
    ];
  };

  nativeInstallCheckInputs = [
    bats
    shellcheck
  ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/lib/approval-wait" "$out/share/ssh-signing-wait/shim"
    cp "$src/lib/approval-wait.sh" "$out/lib/approval-wait/approval-wait.sh"
    substitute "$src/ssh-signing-wait.sh" "$out/bin/ssh-signing-wait" \
      --replace-fail '@approvalWaitLib@' "$out/lib/approval-wait/approval-wait.sh" \
      --replace-fail '@realSsh@' ${lib.escapeShellArg realSshBin} \
      --replace-fail '@runtimePath@' ${lib.escapeShellArg runtimePath}
    chmod u+x,go+rx "$out/bin/ssh-signing-wait"
    ln -s ssh-signing-wait "$out/bin/ssh"
    ln -s ../../../bin/ssh-signing-wait "$out/share/ssh-signing-wait/shim/ssh"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    shellcheck -s sh -x -P "$src" "$src/lib/approval-wait.sh" "$src/ssh-signing-wait.sh"
    SSH_SIGNING_WAIT_BIN_DIR="$out/bin" \
      SSH_SIGNING_WAIT_SHIM_DIR="$out/share/ssh-signing-wait/shim" \
      bats --print-output-on-failure "$src/test/ssh-signing-wait.bats"
    runHook postInstallCheck
  '';

  meta = {
    description = "SSH wrapper that waits while away, collates 1Password prompts, and retries timeouts";
    platforms = lib.platforms.darwin;
    mainProgram = "ssh-signing-wait";
  };
}
