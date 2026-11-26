{ inputs, ... }: {
  flake.spine.homeModules.zshmul = { lib, pkgs, ... }: {
    imports = [ inputs.zshmul.homeManagerModules.default ];

    programs.zshmul = {
      enable = lib.mkDefault true;
      installPackage = lib.mkDefault true;
      # zshmul's own default includes tshmux.packages.<system>.default, but spine
      # already installs the Home-Manager-configured tshmux via modules/tshmux.nix.
      # Two different tshmux derivations collide on bin/tshmux in home.path's
      # buildEnv (ignoreCollisions = false). Restate the list without tshmux;
      # lib.mkDefault overrides the option default and stays user-overridable.
      extraPackages = lib.mkDefault (with pkgs; [
        lazygit
        bat
        tree
        xclip
        wl-clipboard
      ]);
    };
  };
}
