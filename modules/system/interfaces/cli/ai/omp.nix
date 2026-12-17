{
  flake.modules.homeManager.desktop-personal =
    { lib, pkgs, ... }:
    let
      # Use the upstream release binary without adding another nixpkgs input.
      omp = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "omp";
        version = "19.7.0";

        src = pkgs.fetchurl {
          url = "https://github.com/can1357/oh-my-pi/releases/download/v${finalAttrs.version}/omp-linux-x64";
          hash = "sha256-EFmJWDIR3dsTqcVsDmcfOA4z8Vq39+SgQlDn6qRBohY=";
        };

        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        buildInputs = [ pkgs.stdenv.cc.cc.lib ];
        dontUnpack = true;
        # Preserve Bun's embedded program in the release executable.
        dontStrip = true;

        installPhase = ''
          runHook preInstall
          install -Dm755 "$src" "$out/bin/omp"
          runHook postInstall
        '';

        doInstallCheck = true;
        installCheckPhase = ''
          runHook preInstallCheck
          mkdir -p "$TMPDIR/omp-home"
          test "$(HOME="$TMPDIR/omp-home" "$out/bin/omp" --version)" = "omp/${finalAttrs.version}"
          runHook postInstallCheck
        '';

        meta = {
          description = "Oh My Pi terminal coding agent";
          homepage = "https://omp.sh";
          license = lib.licenses.mit;
          mainProgram = "omp";
          platforms = [ "x86_64-linux" ];
        };
      });
    in
    {
      home.packages = [ omp ];
    };
}
