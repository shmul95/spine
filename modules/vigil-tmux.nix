{ inputs, lib, ... }: {
  flake.spine.homeModules.vigil-tmux = {
    imports = [ inputs."vigil-tmux".homeManagerModules.default ];
    programs."vigil-tmux".enable = lib.mkDefault true;
  };
}
