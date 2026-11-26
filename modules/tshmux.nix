{ inputs, lib, ... }: {
  flake.spine.homeModules.tshmux = {
    imports = [ inputs.tshmux.homeManagerModules.default ];

    programs.tshmux = {
      enable = lib.mkDefault true;
      installPackage = lib.mkDefault true;
      setAsDefaultTmux = lib.mkDefault true;
      enableSessionRestore = lib.mkDefault true;
      clipboard.enable = lib.mkDefault true;
    };
  };
}
