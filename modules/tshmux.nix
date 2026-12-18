{ inputs, lib, ... }: {
  flake.spine.homeModules.tshmux = {
    imports = [ inputs.tshmux.homeManagerModules.default ];

    programs.tshmux = {
      enable = lib.mkDefault true;
      installPackage = lib.mkDefault true;
      setAsDefaultTmux = lib.mkDefault true;
      enableSessionRestore = lib.mkDefault true;
      clipboard.enable = lib.mkDefault true;
      # Suite default: vigil rides along with tshmux (before phase 14 spine
      # enabled programs."vigil-tmux" itself). The cascade lives in tshmux.
      vigil.enable = lib.mkDefault true;
    };
  };
}
