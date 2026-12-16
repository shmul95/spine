# Settings composer: a generic, pack-agnostic registry of JSON settings
# fragments. Anything (a pack, a host) contributes a fragment under
# `programs.agentConfig.settings.<name>`; the fragments are merged in
# lexicographic order of fragment name, then `userOverrides` is applied last.
#
# A top-level key set by two fragments is an assertion failure, unless the key
# is listed in `mergeKeys` (attrsets merge recursively, lists concatenate).
#
# Spine never sets `enable`; hosts do. The merged JSON passes through the
# world-readable Nix store, so fragments must never carry credentials.
{ ... }: {
  flake.spine.homeModules.settings-composer = { config, lib, pkgs, ... }:
    let
      cfg = config.programs.agentConfig;
      m = import ./_settings-merge.nix { inherit lib; } {
        fragments = cfg.settings;
        inherit (cfg) mergeKeys userOverrides;
      };
    in {
      options.programs.agentConfig = {
        enable = lib.mkEnableOption "composed agent settings file";
        settings = lib.mkOption {
          type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
          default = { };
          description = "Settings fragments: fragment name -> JSON attrset.";
        };
        userOverrides = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
          description = "JSON attrset applied last; may override any key.";
        };
        mergeKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Top-level keys deep-merged across fragments instead of conflicting.";
        };
        configDir = lib.mkOption {
          type = lib.types.str;
          default = ".claude";
          description = "Config directory, relative to the home directory.";
        };
        rendered = lib.mkOption {
          type = lib.types.nullOr (lib.types.attrsOf lib.types.anything);
          readOnly = true;
          internal = true;
          default = if cfg.enable then m.merged else null;
          description = "Merged settings, or null when disabled.";
        };
      };

      config = lib.mkIf cfg.enable {
        # A real file, not a store symlink, so the client can still edit it.
        home.activation.spineSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${import ./_settings-install.nix { inherit pkgs; }}/bin/spine-settings-install \
            ${pkgs.writeText "agent-settings.json" (builtins.toJSON cfg.rendered)} \
            "$HOME/${cfg.configDir}"
        '';

        assertions = map
          (c: {
            assertion = false;
            message = "programs.agentConfig: top-level key '${c.key}' is set by fragments "
              + lib.concatMapStringsSep " and " (o: "'${o}'") c.owners
              + "; list it in programs.agentConfig.mergeKeys to deep-merge or set it in userOverrides";
          })
          m.conflicts;
      };
    };
}
