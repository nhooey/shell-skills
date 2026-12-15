{
  description = "Development-only flake inputs for shell-skills";

  inputs = {
    # Named with a `dev-` prefix so `flake-parts` `partitions` (`inputs //
    # extraInputs`) does not shadow the root flake's `nixpkgs`, `flake-parts`,
    # `systems`, or `agent-skills-nix` inside the `dev` partition, while still
    # deduplicating those transitive inputs within `dev/flake.lock`.
    dev-nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    dev-flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "dev-nixpkgs";
    };

    dev-systems.url = "github:nix-systems/default";

    dev-agent-skills-nix = {
      url = "github:nhooey/agent-skills-nix";
      inputs = {
        nixpkgs.follows = "dev-nixpkgs";
        flake-parts.follows = "dev-flake-parts";
        systems.follows = "dev-systems";
        devshell.follows = "devshell";
        treefmt-nix.follows = "treefmt-nix";
      };
    };

    devshell = {
      url = "github:numtide/devshell";
      inputs.nixpkgs.follows = "dev-nixpkgs";
    };

    document-skills = {
      url = "github:nhooey/document-skills";
      inputs = {
        nixpkgs.follows = "dev-nixpkgs";
        flake-parts.follows = "dev-flake-parts";
        systems.follows = "dev-systems";
        treefmt-nix.follows = "treefmt-nix";
        agent-skills-nix.follows = "dev-agent-skills-nix";
      };
    };

    # The `skill-citations` tool and the `citations-<skill>` checks.
    skill-authoring-skills = {
      url = "github:nhooey/skill-authoring-skills";
      inputs = {
        nixpkgs.follows = "dev-nixpkgs";
        systems.follows = "dev-systems";
        flake-parts.follows = "dev-flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        agent-skill-flake.follows = "dev-agent-skills-nix";
      };
    };

    # CC Safety Net's plugin build, whose hook `rulebook test` runs the
    # rulebook's fixtures through, in the dev shell and in
    # `checks.cc-safety-net-rulebook-shell-hygiene`. Pinned by dev/flake.lock
    # to the rev nhooey/agent-plugins-nixpkgs installs.
    cc-safety-net = {
      url = "github:kenryu42/cc-safety-net/plugin";
      flake = false;
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "dev-nixpkgs";
    };
  };

  outputs = _: { };
}
