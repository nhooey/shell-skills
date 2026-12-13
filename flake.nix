{
  description = "shell-skills: Coding agent skills for shell commands that act only on what they name, as a Nix flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Only for terminal-notifier: 3.1.0 is arm64, where the 2.0.0 in
    # `nixpkgs` runs under Rosetta. A separate pin moves nothing else.
    nixpkgs-terminal-notifier.url = "github:NixOS/nixpkgs/nixos-unstable";
    systems.url = "github:nix-systems/default";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    # Declared explicitly even though `agent-skills-nix` already pulls in
    # `treefmt-nix` transitively: this flake owns its formatter toolchain
    # rather than borrowing a dependency's. The consumer below `follows` this
    # input so the whole tree resolves to one version.
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # `agent-skills-nix` is the builder library, not a skill — it turns skill
    # directories into installable flakes and aggregates them, and exports the
    # `flakeModules.devshellSkills` flake-parts module that wires the dev shell
    # below (motd + install-skills startup + the ci/dev/maintenance command
    # trio + the reap-skills/update-skills-devshell pair). That module bundles
    # numtide/devshell, so this flake needs no `devshell` input of its own. It
    # carries zero skill inputs, so keeping it here does not drag the skill mesh
    # into the root lock; the dev-shell skill sources live only in the
    # `skills-devshell/` sub-flake's lock and are invoked at RUNTIME.
    agent-skills-nix = {
      url = "github:nhooey/agent-skills-nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    # The `skill-citations` tool and the `citations-<skill>` checks.
    skill-authoring-skills = {
      url = "github:nhooey/skill-authoring-skills";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        agent-skill-flake.follows = "agent-skills-nix";
      };
    };
    # CC Safety Net's plugin build, whose hook `rulebook test` runs the
    # rulebook's fixtures through, in the dev shell and in
    # `checks.cc-safety-net-rulebook-shell-hygiene`. Pinned by flake.lock
    # to the rev nhooey/agent-plugins-nixpkgs installs.
    cc-safety-net = {
      url = "github:kenryu42/cc-safety-net/plugin";
      flake = false;
    };
    document-skills = {
      url = "github:nhooey/document-skills";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        agent-skills-nix.follows = "agent-skills-nix";
      };
    };
  };

  outputs =
    {
      nixpkgs,
      flake-parts,
      agent-skills-nix,
      ...
    }@inputs:
    let
      # The skills this repo outputs: every skill under ./skills built into
      # per-skill packages plus the base install/preview apps. The dev-shell
      # skill set is NOT an output here — it lives in the `skills-devshell/`
      # sub-flake and is invoked at runtime by the dev shell below.
      base = agent-skills-nix.lib.mkAllSkillsFlake {
        inherit nixpkgs;
        source = import ./source.nix;
        skillsDir = ./skills;
        packagePrefix = "agent-skill-";
        # Ship the reference pages a SKILL.md links beside it (examples.md,
        # commands.md, ...), plus harness-specific and optional tier files; by
        # default only SKILL.md, references/ and scripts/ are installed.
        # Lower-case names only, so a skill's README.md stays in the repo for
        # people instead of being installed.
        extraDirs = [
          "harness"
          "model-tiers"
        ];
        extraFiles = [ "[a-z]*.md" ];
        # Name the aggregate by owner+topic (agent-skills-nhooey-shell-all)
        # rather than the owner-wide `agent-skills-nhooey-all`. The owner-wide
        # key would collide across all repos this owner publishes under
        # agent-skills-nixpkgs / nur-packages' last-write-wins `//` merge; the
        # owner+topic name is resolvable and unique, mirroring git-skills's
        # `agent-skills-nhooey-git-all`. The aggregate carries the home-manager
        # `isFlakeSkillsEnv` passthru itself, so `default` is directly
        # installable.
        name = "agent-skills-nhooey-shell-all";
      };
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import inputs.systems;
      imports = [
        # Bundles numtide/devshell + the whole dev-shell skills convention
        # (motd, install-skills startup, the ci/dev/maintenance command trio,
        # and the reap-skills/update-skills-devshell pair). Configured via the
        # `agent-skills-nix.devshellSkills` options block below. The dev-shell
        # skill set (the git/GitHub pack plus agent-skills-nixpkgs' `authoring`
        # combination) is defined in the runtime `skills-devshell/` sub-flake
        # and invoked at RUNTIME, never as a root input, so this repo keeps zero
        # skill inputs in its own lock.
        inputs.agent-skills-nix.flakeModules.devshellSkills
        inputs.treefmt-nix.flakeModule
      ];

      # Keep shell-skills' custom banner; the module's generated motd is
      # overridden by passing `motd` here.
      agent-skills-nix.devshellSkills = {
        name = "shell-skills";
        motd = ''
          {bold}{14}🚀 Entering shell-skills dev shell{reset}
          Run {bold}menu{reset} to list available commands.
        '';
      };
      perSystem =
        {
          system,
          pkgs,
          lib,
          ...
        }:
        let
          # tools/rulebook.py with node on its PATH and the pinned CC Safety
          # Net plugin as its default `--plugin`.
          rulebook = pkgs.writeShellApplication {
            name = "rulebook";
            runtimeInputs = [
              pkgs.nodejs
              pkgs.python3
            ];
            text = ''
              exec python3 ${./tools/rulebook.py} --plugin ${inputs.cc-safety-net} "$@"
            '';
          };
          inherit (inputs.nixpkgs-terminal-notifier.legacyPackages.${system}) terminal-notifier;
          # macOS-only commands. Building one runs its tests, so each is a
          # check as well as a package.
          darwinCommands = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
            onepassword-dialog-watcher = pkgs.callPackage ./commands/onepassword-dialog-watcher/package.nix {
              inherit terminal-notifier;
            };
            ssh-signing-wait = pkgs.callPackage ./commands/ssh-signing-wait/package.nix {
              inherit terminal-notifier;
            };
          };
          # On Apple silicon, every Mach-O executable the watcher runs from
          # the store, itself and terminal-notifier, has an arm64 slice.
          appleSiliconChecks =
            lib.optionalAttrs (pkgs.stdenv.hostPlatform.isDarwin && pkgs.stdenv.hostPlatform.isAarch64)
              {
                onepassword-dialog-watcher-native-arm64 =
                  pkgs.runCommand "onepassword-dialog-watcher-native-arm64"
                    {
                      nativeBuildInputs = [
                        pkgs.cctools
                        pkgs.file
                      ];
                      watcher = darwinCommands.onepassword-dialog-watcher;
                      terminalNotifier = terminal-notifier;
                    }
                    (builtins.readFile ./commands/onepassword-dialog-watcher/check-native-arm64.sh);
              };
        in
        {
          packages = base.packages.${system} // darwinCommands;

          apps = base.apps.${system} // {
            inherit (inputs.skill-authoring-skills.apps.${system}) skill-citations;
          };

          # `verify` for every skill with a citations.lock.json, a build of
          # every skill package so a broken install layout fails the check
          # (`default` is the aggregate under another name), each CC Safety
          # Net rulebook's own `tests` fixtures run through the plugin's hook
          # by `rulebook test` with `nix` as a transparent wrapper, as the
          # README recommends, that tool's unit tests, on macOS each
          # command's build, which runs its tests, and on Apple silicon that
          # the watcher runs no x86_64-only binary.
          checks =
            inputs.skill-authoring-skills.lib.citationChecks {
              inherit pkgs;
              root = ./.;
            }
            // removeAttrs base.packages.${system} [ "default" ]
            // darwinCommands
            // appleSiliconChecks
            // lib.genAttrs' [ "shell-hygiene" "shell-hygiene-secrets" ] (
              name:
              lib.nameValuePair "cc-safety-net-rulebook-${name}" (
                pkgs.runCommand "cc-safety-net-rulebook-${name}" { } ''
                  ${lib.getExe rulebook} test --transparent-wrapper nix ${
                    ./.cc-safety-net/rules + "/${name}/rulebook.json"
                  }
                  touch $out
                ''
              )
            )
            // {
              rulebook-tests =
                pkgs.runCommand "rulebook-tests"
                  {
                    nativeBuildInputs = [ pkgs.python3 ];
                  }
                  ''
                    cp -r ${./tools} tools
                    cp -r ${./tests} tests
                    python3 -I -m unittest discover -s tests -p 'test_*.py'
                    touch $out
                  '';
            };

          devshells.default.commands = [
            {
              category = "ci";
              name = "rulebook";
              help = "rulebook test: run the CC Safety Net rulebooks' fixtures through the hook";
              package = rulebook;
            }
            {
              category = "skills";
              name = "skill-citations";
              help = "lock, verify or drift-check a skill's upstream citations";
              package = inputs.skill-authoring-skills.packages.${system}.skill-citations;
            }
          ];

          # `nix fmt` runs nixfmt over `.nix`, ruff over `.py`, and prettier
          # over `.md` / `.yaml`;
          # the module also surfaces a `checks.${system}.treefmt` so `nix flake
          # check` fails on any unformatted file. prettier's includes are pinned
          # to markdown and YAML so it leaves the JSON files (the CC Safety Net
          # rulebook, `citations.lock.json`) as their tools write them — add
          # formatters here as other tracked file types arrive.
          treefmt = {
            projectRootFile = "flake.nix";
            programs.nixfmt.enable = true;
            programs.ruff-format.enable = true;
            programs.prettier.enable = true;
            settings.formatter.prettier.includes = [
              "*.md"
              "*.yaml"
              "*.yml"
            ];
            # skill-citations writes this skill's footnotes straight after its
            # last list, where prettier would indent them into the list; its
            # `verify` then fails.
            settings.formatter.prettier.excludes = [
              "skills/shell-hygiene/references/secrets-through-secretspec.md"
            ];
            settings.formatter.markdown-sentence-per-line = {
              command = pkgs.lib.getExe inputs.document-skills.packages.${system}.markdown-sentence-per-line;
              includes = [ "*.md" ];
            };
          };

          # The devshellSkills module (imported above) supplies this devShell's
          # name, motd, the install-skills startup that reconciles the runtime
          # `skills-devshell/` sub-flake at project scope, the ci/dev/maintenance
          # command trio (check / fmt / update-flake), and the skills commands
          # (reap-skills / update-skills-devshell). This repo adds the
          # `rulebook` and `skill-citations` commands, in
          # `devshells.default.commands` above.
        };
    };
}
