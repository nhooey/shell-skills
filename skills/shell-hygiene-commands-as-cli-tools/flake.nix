{
  description = "shell-hygiene-commands-as-cli-tools: Coding-agent skill — a command run more than once becomes a documented command-line tool in the project, with commands, options and a dev shell entry, never a scratchpad script or a recipe in prose";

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
      skillName = "shell-hygiene-commands-as-cli-tools";
      src = ./.;
    };
}
