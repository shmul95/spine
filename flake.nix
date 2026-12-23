{
  description = "spine — thin Home Manager distribution for the shmul95 ecosystem";

  # Spine sees ROOTS only (phase 14, TREE-06). Everything below a root (vigil
  # under tshmux, djinn under shmulvim, gsd/rea/shmulsidian-pack under
  # shmulcode, hermes-agent under hermes-shmulsidian) is reached through that
  # root and stays in the root's own lock. import-tree is deliberately not
  # followed (the packs use different, API-incompatible import-tree flakes).
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";

    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    tshmux.url = "github:shmul95/tshmux";
    tshmux.inputs.nixpkgs.follows = "nixpkgs";
    tshmux.inputs.home-manager.follows = "home-manager";
    zshmul.url = "github:shmul95/zshmul";
    zshmul.inputs.nixpkgs.follows = "nixpkgs";
    zshmul.inputs.home-manager.follows = "home-manager";
    shmulvim.url = "github:shmul95/shmulvim";
    shmulvim.inputs.nixpkgs.follows = "nixpkgs";
    shmulvim.inputs.home-manager.follows = "home-manager";
    # hyprmux: shmulvim + tshmux composed under one keymap (modules/hyprmux.nix, opt-in).
    hyprmux.url = "github:shmul95/hyprmux";
    hyprmux.inputs.nixpkgs.follows = "nixpkgs";
    hyprmux.inputs.home-manager.follows = "home-manager";
    hyprmux.inputs.flake-parts.follows = "flake-parts";
    hyprmux.inputs.import-tree.follows = "import-tree";

    shmulcode.url = "github:shmul95/shmulcode";
    shmulcode.inputs.nixpkgs.follows = "nixpkgs";
    shmulcode.inputs.home-manager.follows = "home-manager";

    "hermes-shmulsidian".url = "github:shmul95/hermes-shmulsidian";
    "hermes-shmulsidian".inputs.nixpkgs.follows = "nixpkgs";
    "hermes-shmulsidian".inputs.hermes-agent.inputs.home-manager.follows = "home-manager";
    # One shmulsidian-pack copy for shmulcode and hermes-shmulsidian (TREE-06).
    # tests/lock-single-node.sh asserts the lock keeps exactly one node.
    "hermes-shmulsidian".inputs.shmulsidian-pack.follows = "shmulcode/shmulsidian-pack";
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-linux" ];
      imports =
        [ ./modules/_builder.nix ]
        ++ [ (inputs.import-tree ./modules) ];
    };
}
