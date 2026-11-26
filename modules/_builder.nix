{ lib, config, ... }: {
  options.flake.spine.homeModules = lib.mkOption {
    type = lib.types.attrsOf lib.types.deferredModule;
    default = { };
  };

  config.flake.homeManagerModules.default = {
    imports = lib.attrValues config.flake.spine.homeModules
      ++ [ { home.stateVersion = lib.mkDefault "25.05"; } ];
  };
}
