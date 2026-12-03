{
  description = "shell-hygiene-secrets-through-secretspec: Coding-agent skill — read secrets through SecretSpec with a reason, at the moment of use, and never write them anywhere";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    agent-skills-nix = {
      url = "github:nhooey/agent-skills-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, agent-skills-nix, ... }:
    agent-skills-nix.lib.mkSkillFlake {
      inherit nixpkgs;
      source = import ../../source.nix;
      skillName = "shell-hygiene-secrets-through-secretspec";
      src = ./.;
    };
}
