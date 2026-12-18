{ inputs, lib, ... }: {
  flake.spine.homeModules.shmulvim = {
    imports = [ inputs.shmulvim.homeManagerModules.default ];
    programs.shmulvim = {
      installPackage = lib.mkDefault true;
      # Suite default: djinn rides along with shmulvim (the cascade lives in
      # shmulvim, which imports the djinn module itself).
      djinn.enable = lib.mkDefault true;
    };

    # Suite-layer VALUES for djinn (kept here, not in djinn, so djinn's
    # standalone defaults stay unchanged).
    programs.djinn = {
      model = lib.mkDefault "deepseek-flash";
      base_url = lib.mkDefault "https://api.deepseek.com/anthropic";
      api_key_env = lib.mkDefault "DEEPSEEK_API_KEY";
    };
  };
}
