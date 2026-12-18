{ inputs, lib, ... }: {
  flake.spine.homeModules.hermes-shmulsidian = {
    imports = [ inputs."hermes-shmulsidian".homeManagerModules.default ];
    programs."hermes-shmulsidian".enable = lib.mkDefault true;
  };

  # `container` and `general` are inert unless their own enable is set.
  flake.spine.nixosModules.hermes-shmulsidian = {
    imports = [
      inputs."hermes-shmulsidian".nixosModules.default
      inputs."hermes-shmulsidian".nixosModules.container
      inputs."hermes-shmulsidian".nixosModules.general
    ];
  };
}
