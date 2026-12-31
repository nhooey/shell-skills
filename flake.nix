{
  description = "shell-skills: Coding agent skills for shell commands that act only on what they name, as a Nix flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    systems.url = "github:nix-systems/default";

    # `agent-skills-nix` is the builder library, not a skill — it turns skill
    # directories into installable flakes and aggregates them. It carries zero
    # skill inputs, so keeping it here does not drag the skill mesh into the
    # root lock; project AI skills are declared in `.agents/skills.yaml`.
    agent-skills-nix = {
      url = "github:nhooey/agent-skills-nix";
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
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
      # per-skill packages, paired with discovered `norma` v1.0 check-fragments
      # catalogs attached via `passthru.checkFragments`. Project AI skills for
      # contributors are declared separately in `.agents/skills.yaml`.
      base = agent-skills-nix.lib.mkAllSkillsFlake {
        inherit nixpkgs;
        source = import ./source.nix;
        skillsDir = ./skills;
        packagePrefix = "agent-skill-";
        checkFragments = agent-skills-nix.lib.discoverCheckFragments ./linters;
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
      systems = agent-skills-nix.lib.defaultSystems;
      imports = [
        inputs.flake-parts.flakeModules.partitions
      ];

      partitionedAttrs = {
        checks = "dev";
        devShells = "dev";
        formatter = "dev";
      };

      partitions.dev = {
        extraInputsFlake = ./dev;
        module = {
          imports = [
            ./dev/flake-module.nix
            inputs.agent-skills-nix.flakeModules.skillChecks
          ];
        };
      };

      perSystem =
        { system, ... }:
        {
          packages = base.packages.${system};
        };
    };
}
