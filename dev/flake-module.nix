{
  inputs,
  self,
  ...
}:
{
  imports = [
    inputs.devshell.flakeModule
    inputs.treefmt-nix.flakeModule
  ];

  perSystem =
    {
      system,
      pkgs,
      lib,
      ...
    }:
    let
      # scripts/rulebook.py with node on its PATH and the pinned CC Safety
      # Net plugin as its default `--plugin`.
      rulebook = pkgs.writeShellApplication {
        name = "rulebook";
        runtimeInputs = [
          pkgs.nodejs
          pkgs.python3
        ];
        text = ''
          exec python3 ${../scripts/rulebook.py} --plugin ${inputs.cc-safety-net} "$@"
        '';
      };
    in
    {
      # `verify` for every skill with a citations.lock.json, a build of
      # every skill package so a broken install layout fails the check
      # (`default` is the aggregate under another name), each CC Safety
      # Net rulebook's own `tests` fixtures run through the plugin's hook
      # by `rulebook test` with `nix` as a transparent wrapper, as the
      # README recommends, and that tool's unit tests.
      checks =
        inputs.skill-authoring-skills.lib.citationChecks {
          inherit pkgs;
          root = ../.;
        }
        // removeAttrs self.packages.${system} [ "default" ]
        // lib.genAttrs' [ "shell-hygiene" "shell-hygiene-secrets" ] (
          name:
          lib.nameValuePair "cc-safety-net-rulebook-${name}" (
            pkgs.runCommand "cc-safety-net-rulebook-${name}" { } ''
              ${lib.getExe rulebook} test --transparent-wrapper nix ${../rulebooks + "/${name}/rulebook.json"}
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
                cp -r ${../scripts} scripts
                cp -r ${../tests} tests
                python3 -I -m unittest discover -s tests -p 'test_*.py'
                touch $out
              '';
        };

      devshells.default = {
        name = "shell-skills";
        motd = ''
          {bold}{14}🚀 Entering shell-skills dev shell{reset}
          Run {bold}menu{reset} to list available commands.
        '';
        commands = [
          # ci
          {
            category = "ci";
            name = "check";
            help = "run all flake checks";
            command = "nix flake check";
          }
          {
            category = "ci";
            name = "rulebook";
            help = "rulebook test: run the CC Safety Net rulebooks' fixtures through the hook";
            package = rulebook;
          }

          # dev
          {
            category = "dev";
            name = "fmt";
            help = "format Nix, Python, Markdown, and YAML files";
            command = "nix fmt";
          }

          # maintenance
          {
            category = "maintenance";
            name = "update-flake";
            help = "update flake.lock inputs";
            command = "nix flake update";
          }

          # skills
          {
            category = "skills";
            name = "skill-citations";
            help = "lock, verify or drift-check a skill's upstream citations";
            package = inputs.skill-authoring-skills.packages.${system}.skill-citations;
          }
        ];
      };

      # `nix fmt` runs nixfmt over `.nix`, ruff over `.py`, yamlfmt over
      # `.yaml` / `.yml`, and markdown-sentence-per-line over `.md`; the
      # module also surfaces a `checks.${system}.treefmt` so `nix flake
      # check` fails on any unformatted file.
      treefmt = {
        projectRootFile = "flake.nix";
        programs = {
          nixfmt.enable = true;
          ruff-format.enable = true;
          yamlfmt.enable = true;
        };
        settings.formatter.markdown-sentence-per-line = {
          command = pkgs.lib.getExe inputs.document-skills.packages.${system}.markdown-sentence-per-line;
          includes = [ "*.md" ];
        };
      };
    };
}
