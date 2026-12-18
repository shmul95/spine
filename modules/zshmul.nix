{ inputs, lib, ... }: {
  flake.spine.homeModules.zshmul = {
    imports = [ inputs.zshmul.homeManagerModules.default ];

    programs.zshmul = {
      installPackage = lib.mkDefault true;
    };
  };
}
