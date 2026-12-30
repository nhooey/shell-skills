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

    # Keep `citena`'s own pinned `nixpkgs` (no `nixpkgs.follows = "dev-nixpkgs"`)
    # so `citena-graal` hits the Nix store cache cleanly across consumers.
    citena = {
      url = "github:nhooey/citena";
      inputs = {
        flake-parts.follows = "dev-flake-parts";
        systems.follows = "dev-systems";
      };
    };

    dev-agent-skills-nix = {
      url = "github:nhooey/agent-skills-nix";
      inputs = {
        flake-parts.follows = "dev-flake-parts";
        nixpkgs.follows = "dev-nixpkgs";
        systems.follows = "dev-systems";
      };
    };

    devshell = {
      url = "github:numtide/devshell";
      inputs.nixpkgs.follows = "dev-nixpkgs";
    };

    document-skills = {
      url = "github:nhooey/document-skills";
      inputs = {
        agent-skills-nix.follows = "dev-agent-skills-nix";
        flake-parts.follows = "dev-flake-parts";
        nixpkgs.follows = "dev-nixpkgs";
        systems.follows = "dev-systems";
      };
    };

    # Keep `norma`'s own pinned `nixpkgs` (no `nixpkgs.follows = "dev-nixpkgs"`)
    # so `norma-graal` hits the Nix store cache cleanly across consumers.
    norma = {
      url = "github:nhooey/norma";
      inputs = {
        flake-parts.follows = "dev-flake-parts";
        systems.follows = "dev-systems";
      };
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "dev-nixpkgs";
    };
  };

  outputs = _: { };
}
