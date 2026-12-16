{ self, inputs, ... }: {
  perSystem = { pkgs, ... }:
    let
      spine = pkgs.writeShellApplication {
        name = "spine";
        runtimeInputs = with pkgs; [ git jq nix coreutils gnugrep inetutils ];
        text = builtins.readFile ../cli/spine.sh;
      };
    in {
      packages.spine = spine;
      apps.spine = { type = "app"; program = "${spine}/bin/spine"; };
      checks.cli = pkgs.runCommand "spine-cli-tests"
        { nativeBuildInputs = with pkgs; [ bash git jq coreutils gnugrep inetutils ]; } ''
        export SPINE_SH=${../cli/spine.sh}
        bash ${../cli/tests/run.sh} ${../cli/tests}
        echo ok > $out
      '';
    };
}
