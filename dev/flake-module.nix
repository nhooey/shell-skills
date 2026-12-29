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
      allSkills = self.packages.${system}.agent-skills-nhooey-shell-all;
      citena = inputs.citena.packages.${system}.default;
      citenaSchemas = inputs.citena.packages.${system}.schemas;
      norma = inputs.norma.packages.${system}.default;
      normaSchemas = inputs.norma.packages.${system}.schemas;
      harnessSpecs = inputs.norma.inputs.agent-harness-specs.packages.${system}.registry;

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

      # scripts/check_fragments.py with norma, shfmt, and check-jsonschema on PATH.
      checkFragments = pkgs.writeShellApplication {
        name = "check-fragments";
        runtimeInputs = [
          norma
          pkgs.check-jsonschema
          pkgs.python3
          pkgs.shfmt
        ];
        text = ''
          exec python3 ${../scripts/check_fragments.py} "$@"
        '';
      };
    in
    {
      # Offline Citena citation verification, norma v1.0 check-fragments
      # validation, skill package builds, mechanical skill checks, CC Safety
      # Net rulebook fixtures, and Python unit tests.
      checks =
        removeAttrs self.packages.${system} [ "default" ]
        // lib.genAttrs' [ "shell-hygiene" "shell-hygiene-secrets" ] (
          name:
          lib.nameValuePair "cc-safety-net-rulebook-${name}" (
            pkgs.runCommand "cc-safety-net-rulebook-${name}" { } ''
              ${lib.getExe rulebook} test --transparent-wrapper nix ${../rulebooks + "/${name}/rulebook.json"}
              touch "$out"
            ''
          )
        )
        // {
          citena-verify =
            pkgs.runCommand "citena-verify"
              {
                nativeBuildInputs = [
                  citena
                  pkgs.check-jsonschema
                ];
              }
              ''
                check-jsonschema --schemafile ${citenaSchemas}/config.schema.json ${../citena/citena.yaml}
                check-jsonschema --schemafile ${citenaSchemas}/sources.schema.json ${../citena/sources.yaml}
                check-jsonschema --schemafile ${citenaSchemas}/citations.schema.json ${../citena/citations.yaml}
                citena verify --project ${../citena} --full-audit --public-only
                touch "$out"
              '';

          norma-check-fragments = pkgs.runCommand "norma-check-fragments" { } ''
            ${lib.getExe checkFragments} verify \
              --catalog ${../linters/shell-hygiene/check-fragments.yaml} \
              --schema ${normaSchemas}/check-fragments.schema.json \
              --policy ${../tests/fixtures/norma-policy.yaml} \
              --harness-specs ${harnessSpecs} \
              --fixtures ${../tests/fixtures/command-guard-fixtures.json}
            touch "$out"
          '';

          python-tests =
            pkgs.runCommand "python-tests"
              {
                nativeBuildInputs = [ pkgs.python3 ];
              }
              ''
                cp -r ${../scripts} scripts
                cp -r ${../tests} tests
                python3 -I -m unittest discover -s tests -p 'test_*.py'
                touch "$out"
              '';

          skill-lock = inputs.agent-skills-nix.lib.mkSkillLockCheck {
            inherit pkgs;
            lockFile = ../flake.lock;
          };

          skill-public-leak = inputs.agent-skills-nix.lib.mkPublicLeakCheck {
            inherit pkgs;
            paths = [
              ../AGENTS.md
              ../README.md
              ../citena/citena.yaml
              ../citena/citations.yaml
              ../citena/sources.yaml
              ../linters
              ../rulebooks
              ../skills
            ];
          };

          skill-shipped-links = inputs.agent-skills-nix.lib.mkShippedLinksCheck {
            inherit pkgs;
            skills = allSkills;
          };

          skills-manifest-schema = inputs.agent-skills-nix.lib.mkSkillsManifestCheck {
            inherit pkgs;
            manifestFile = ../.agents/skills.yaml;
          };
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
            name = "check-fragments";
            help = "validate norma v1.0 check-fragments catalogs and fixtures";
            package = checkFragments;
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
            help = "update root and dev flake.lock inputs";
            command = "nix flake update && nix flake update --flake ./dev";
          }

          # skills
          {
            category = "skills";
            name = "citena";
            help = "verify, pin, and drift-check citations in citena/";
            package = citena;
          }
          {
            category = "skills";
            name = "norma";
            help = "resolve and verify norma v1.0 check-fragments catalogs";
            package = norma;
          }
        ];
      };

      # `nix fmt` runs nixfmt over `.nix`, ruff over `.py`, yamlfmt over
      # `.yaml` / `.yml`, and markdown-sentence-per-line over `.md`; the
      # module also surfaces a `checks.${system}.treefmt` so `nix flake
      # check` fails on any unformatted file. Vendored upstream snapshots
      # under `citena/snapshots/` are excluded so their exact SHA-256 digests
      # remain intact.
      treefmt = {
        projectRootFile = "flake.nix";
        settings.global.excludes = [ "citena/snapshots/**" ];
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
