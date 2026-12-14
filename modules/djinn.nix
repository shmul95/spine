{ inputs, lib, ... }: {
  flake.spine.homeModules.djinn = {
    imports = [ inputs.djinn.homeManagerModules.default ];

    programs.djinn = {
      enable = lib.mkDefault true;
      model = lib.mkDefault "deepseek-flash";
      base_url = lib.mkDefault "https://api.deepseek.com/anthropic";
      api_key_env = lib.mkDefault "DEEPSEEK_API_KEY";
    };
  };
}
