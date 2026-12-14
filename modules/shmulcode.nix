{ inputs, lib, ... }: {
  flake.spine.homeModules.shmulcode = {
    imports = [ inputs.shmulcode.homeManagerModules.default ];
    programs.shmulcode.enable = lib.mkDefault true;
  };
}
