{
  description = "shell-hygiene-symbolic-permission-modes: Coding-agent skill — set file permissions with symbolic modes such as ug+rw, never octal numbers";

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
      skillName = "shell-hygiene-symbolic-permission-modes";
      src = ./.;
    };
}
