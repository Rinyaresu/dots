{
  flake.modules.homeManager.desktop-personal =
    { lib, pkgs, ... }:
    let
      tern = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "stencil-tern";
        version = "1.0.2";

        src = pkgs.fetchurl {
          url = "https://github.com/stencil-hq/tern/releases/download/v${finalAttrs.version}/Tern-${finalAttrs.version}-linux-x86_64.tar.gz";
          hash = "sha256-NGXfcuDQF6ykElnilY/edklBXGs4fJDXm1Hfv5K0Bbo=";
        };

        nativeBuildInputs = [
          pkgs.autoPatchelfHook
          pkgs.makeWrapper
        ];
        buildInputs = [ pkgs.stdenv.cc.cc.lib ];
        runtimeDependencies = map lib.getLib (
          with pkgs;
          [
            alsa-lib
            libglvnd
            libpulseaudio
            libxcb
            libxkbcommon
            pipewire
            vulkan-loader
            wayland
            webkitgtk_4_1
          ]
        );
        dontConfigure = true;
        dontBuild = true;
        dontStrip = true;

        installPhase = ''
          runHook preInstall
          install -Dm755 tern "$out/bin/tern"
          install -Dm644 -t "$out/share/licenses/stencil-tern" LICENSE THIRD-PARTY-NOTICES.txt
          runHook postInstall
        '';

        postFixup = ''
          wrapProgram "$out/bin/tern" \
            --suffix LD_LIBRARY_PATH : /run/opengl-driver/lib \
            --prefix GIO_EXTRA_MODULES : "${lib.getLib pkgs.glib-networking}/lib/gio/modules" \
            --suffix PATH : "${lib.makeBinPath [ pkgs.zenity ]}"
        '';

        doInstallCheck = true;
        installCheckPhase = ''
          runHook preInstallCheck
          mkdir -p "$TMPDIR/tern-home"
          case "$(HOME="$TMPDIR/tern-home" "$out/bin/tern" --version)" in
            "tern ${finalAttrs.version} "*) ;;
            *) exit 1 ;;
          esac
          runHook postInstallCheck
        '';

        meta = {
          description = "Tern terminal from Stencil";
          homepage = "https://stencil.so/tern";
          license = lib.licenses.mit;
          sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
          mainProgram = "tern";
          platforms = [ "x86_64-linux" ];
        };
      });
    in
    {
      home.packages = [ tern ];
      xdg.desktopEntries."so.stencil.tern" = {
        name = "Tern";
        exec = lib.getExe tern;
        icon = "utilities-terminal";
        terminal = false;
        settings = {
          StartupWMClass = "so.stencil.tern";
          X-TerminalArgExec = "-e";
        };
        categories = [
          "System"
          "TerminalEmulator"
        ];
      };
    };
}
