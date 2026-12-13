{
  description = "shell-hygiene: Coding-agent skill for scoped shell commands — literal PIDs, named deletes, project-local changes, symbolic permissions, SecretSpec secret reads, CLI tools, and long options";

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
      skillName = "shell-hygiene";
      src = ./.;
      extraDirs = [
        "harness"
        "model-tiers"
      ];
      extraFiles = [ "[a-z]*.md" ];
    };
}
