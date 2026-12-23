{ inputs, lib, ... }: {
  # hyprmux: one keymap across nvim, tmux and kitty, composed of what shmulvim and
  # tshmux ship today. Opt-in for now (alongside tshmux/shmulvim, which stay the
  # suite default); a host turns it on with `programs.hyprmux.enable = true`.
  # Long term hyprmux replaces tshmux and shmulvim, and this transition block goes.
  flake.spine.homeModules.hyprmux = { config, ... }:
    let
      vim = config.programs.shmulvim;
      tmux = config.programs.tshmux;
    in {
      imports = [ inputs.hyprmux.homeManagerModules.default ];

      config = lib.mkIf config.programs.hyprmux.enable {
        # Mirror every user-facing option from the old namespaces, so enabling
        # hyprmux only changes what hyprmux means to change (its keymap). mkDefault:
        # a host may still set programs.hyprmux.* directly.
        programs.hyprmux.nvim = {
          installPackage = lib.mkDefault true;
          clipboard = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.clipboard) enable provider register; };
          leader = lib.mkDefault vim.leader;
          shiftwidth = lib.mkDefault vim.shiftwidth;
          scrolloff = lib.mkDefault vim.scrolloff;
          theme = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.theme) name enableItalic enableColorterm; };
          languages = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.languages) list enableTreesitter; };
          lazygit = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.lazygit) enable keymap direction; };
          harpoon = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.harpoon) enable keymaps; };
          telescope = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.telescope) enable keymaps; };
          gitsigns.enable = lib.mkDefault vim.gitsigns.enable;
          explorer = lib.mapAttrs (_: lib.mkDefault) { inherit (vim.explorer) enable keymap; };
        };
        programs.hyprmux.tmux = lib.mapAttrs (_: lib.mkDefault) {
          inherit (tmux) installPackage setAsDefaultTmux enableShellIntegration
            defaultShellCommand enableMouse enableViCopyMode enableSessionRestore
            sessionRestoreInterval;
        } // {
          clipboard.enable = lib.mkDefault tmux.clipboard.enable;
          status = lib.mapAttrs (_: lib.mkDefault) { inherit (tmux.status) position left right; };
          theme = lib.mapAttrs (_: lib.mkDefault) { inherit (tmux.theme) yellow black grayLight grayMedium grayDark; };
        };

        # The old modules stay imported but stop installing (no ~/.tmux.conf or
        # bin/tmux collision). shmulvim stays enabled: its extraConfig is still
        # how editor plugins inject, and hyprmux bridges it. Plain values (no
        # mkForce, defaults-rule): they beat the suite's mkDefaults in tshmux.nix /
        # shmulvim.nix, so a host only sets programs.hyprmux.enable.
        programs.tshmux.enable = false;
        programs.shmulvim.installPackage = false;
        # vigil: with tshmux off, hyprmux itself takes over tshmux's vigil cascade
        # (follows programs.tshmux.vigil.enable), so spine sets nothing here.
      };
    };
}
