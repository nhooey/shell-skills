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
      singleSkill = self.packages.${system}.agent-skill-nhooey-shell-hygiene;
      citena = inputs.citena.packages.${system}.default;
      citenaSchemas = inputs.citena.packages.${system}.schemas;
      norma = inputs.norma.packages.${system}.default;
      normaSchemas = inputs.norma.packages.${system}.schemas;
      harnessSpecs = inputs.norma.inputs.agent-harness-specs.packages.${system}.registry;

      # scripts/check_fragments.py with norma, yq-go, and check-jsonschema on PATH.
      checkFragments = pkgs.writeShellApplication {
        name = "check-fragments";
        runtimeInputs = [
          norma
          pkgs.check-jsonschema
          pkgs.python3
          pkgs.yq-go
        ];
        text = ''
          exec python3 ${../scripts/check_fragments.py} "$@"
        '';
      };

      singlePassthru = singleSkill.passthru or { };
      aggregatePassthru = allSkills.passthru or { };
      passthruChecks = [
        (lib.assertMsg (
          singlePassthru ? checkFragments
        ) "agent-skill-nhooey-shell-hygiene must expose singular passthru.checkFragments")
        (lib.assertMsg (
          !(singlePassthru ? checkFragmentsBySkill)
        ) "agent-skill-nhooey-shell-hygiene must not expose plural passthru.checkFragmentsBySkill")
        (lib.assertMsg (
          aggregatePassthru ? checkFragmentsBySkill
        ) "agent-skills-nhooey-shell-all (default) must expose plural passthru.checkFragmentsBySkill")
        (lib.assertMsg (
          !(aggregatePassthru ? checkFragments)
        ) "agent-skills-nhooey-shell-all (default) must not expose singular passthru.checkFragments")
        (lib.assertMsg (
          aggregatePassthru.checkFragmentsBySkill ? shell-hygiene
        ) "passthru.checkFragmentsBySkill must map `shell-hygiene`")
        (lib.assertMsg (
          builtins.unsafeDiscardStringContext "${singlePassthru.checkFragments}"
          == builtins.unsafeDiscardStringContext "${aggregatePassthru.checkFragmentsBySkill.shell-hygiene}"
        ) "single-skill checkFragments and aggregate checkFragmentsBySkill.shell-hygiene must match")
      ];
    in
    {
      # Offline Citena citation verification, norma v1.0 check-fragments
      # validation and external-enforcer wiring audit, passthru contract
      # checks, skill package builds, mechanical skill checks, and Python unit
      # tests.
      checks = removeAttrs self.packages.${system} [ "default" ] // {
        check-fragments-passthru =
          assert lib.all lib.id passthruChecks;
          pkgs.runCommand "check-fragments-passthru" { } ''
            test -f ${lib.escapeShellArg "${singlePassthru.checkFragments}"}
            test -f ${lib.escapeShellArg "${aggregatePassthru.checkFragmentsBySkill.shell-hygiene}"}
            touch "$out"
          '';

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
            --wiring-dir ${../tests/fixtures/wiring}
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
            help = "validate norma v1.0 check-fragments catalogs and external-enforcer wiring";
            package = checkFragments;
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
