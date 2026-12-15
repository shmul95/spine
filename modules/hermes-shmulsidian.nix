{ inputs, lib, ... }: {
  flake.spine.homeModules.hermes-shmulsidian = {
    imports = [ inputs."hermes-shmulsidian".homeManagerModules.default ];
    programs."hermes-shmulsidian".enable = lib.mkDefault true;
  };

  flake.spine.nixosModules.hermes-shmulsidian = {
    imports = [ inputs."hermes-shmulsidian".nixosModules.default ];
  };
}
