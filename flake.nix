{
  description = "spine — thin Home Manager distribution for the shmul95 ecosystem";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";

    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    tshmux.url = "github:shmul95/tshmux";
    tshmux.inputs.nixpkgs.follows = "nixpkgs";
    zshmul.url = "github:shmul95/zshmul";
    zshmul.inputs.nixpkgs.follows = "nixpkgs";
    zshmul.inputs.tshmux.follows = "tshmux";
    shmulvim.url = "github:shmul95/shmulvim";
    shmulvim.inputs.nixpkgs.follows = "nixpkgs";
    "vigil-tmux".url = "github:shmul95/vigil.tmux";
    "vigil-tmux".inputs.nixpkgs.follows = "nixpkgs";

    djinn.url = "github:shmul95/djinn.nvim";
    djinn.inputs.nixpkgs.follows = "nixpkgs";

    shmulcode.url = "github:shmul95/shmulcode";
    shmulcode.inputs.nixpkgs.follows = "nixpkgs";
    shmulcode.inputs.home-manager.follows = "home-manager";
    shmulcode.inputs.gsd.follows = "gsd";
    shmulcode.inputs.rea.follows = "rea";

    # Packs live here so one `nix flake update gsd` (or `rea`) updates spine and
    # shmulcode together. shmulcode owns the enable logic; spine only collapses
    # the lock. import-tree is deliberately not followed (the packs use
    # different, API-incompatible import-tree flakes).
    gsd.url = "github:shmul95/get-shmul-done";
    gsd.inputs.nixpkgs.follows = "nixpkgs";
    gsd.inputs.home-manager.follows = "home-manager";
    gsd.inputs.flake-parts.follows = "flake-parts";
    rea.url = "github:shmul95/rea-pack";
    rea.inputs.nixpkgs.follows = "nixpkgs";
    rea.inputs.home-manager.follows = "home-manager";
    rea.inputs.flake-parts.follows = "flake-parts";

    hermes-agent.url = "github:NousResearch/hermes-agent";
    hermes-agent.inputs.nixpkgs.follows = "nixpkgs";
    hermes-agent.inputs.home-manager.follows = "home-manager";

    "hermes-shmulsidian".url = "github:shmul95/hermes-shmulsidian";
    "hermes-shmulsidian".inputs.nixpkgs.follows = "nixpkgs";
    "hermes-shmulsidian".inputs.hermes-agent.follows = "hermes-agent";
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-linux" ];
      imports =
        [ ./modules/_builder.nix ]
        ++ [ (inputs.import-tree ./modules) ];
    };
}
