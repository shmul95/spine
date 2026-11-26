{ inputs, lib, ... }: {
  flake.spine.homeModules.shmulvim = {
    imports = [ inputs.shmulvim.homeManagerModules.default ];
    programs.shmulvim = {
      enable = lib.mkDefault true;
      installPackage = lib.mkDefault true;
      clipboard.provider = lib.mkDefault "auto";
    };
  };
}
