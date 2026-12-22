{
  flake.modules.homeManager.desktop-personal =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      tern = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "stencil-tern";
        version = "0.9.58";

        src = pkgs.requireFile rec {
          name = "Tern-${finalAttrs.version}-linux-x86_64.tar.gz";
          hash = "sha256-r/Qvk9S3+UAptAaJpCd564NULP4JdVgm1J28f13EGTQ=";
          message = ''
            Download ${name} from https://build.stencil.so/tern.
            Run nix store prefetch-file "file://$PWD/${name}" from the download directory.
          '';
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
          mainProgram = "tern";
          platforms = [ "x86_64-linux" ];
        };
      });
    in
    {
      options.programs.stencil-tern.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install Stencil Tern using the manually downloaded beta archive.";
      };

      config = lib.mkIf config.programs.stencil-tern.enable {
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
    };
}
