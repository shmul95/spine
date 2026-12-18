{ inputs, lib, ... }: {
  flake.spine.homeModules.zshmul = {
    imports = [ inputs.zshmul.homeManagerModules.default ];

    programs.zshmul = {
      enable = lib.mkDefault true;
      installPackage = lib.mkDefault true;
    };
  };
}
