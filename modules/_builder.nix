{ lib, config, ... }: {
  options.flake.spine.homeModules = lib.mkOption {
    type = lib.types.attrsOf lib.types.deferredModule;
    default = { };
  };

  options.flake.spine.nixosModules = lib.mkOption {
    type = lib.types.attrsOf lib.types.deferredModule;
    default = { };
    description = "Per-tool NixOS modules. The aggregator never names a tool.";
  };

  config.flake.nixosModules.default = {
    imports = lib.attrValues config.flake.spine.nixosModules;
  };

  config.flake.homeManagerModules.default = {
    imports = lib.attrValues config.flake.spine.homeModules
      ++ [ { home.stateVersion = lib.mkDefault "25.05"; } ];
  };
}
