{
  appimageTools,
  coreutils,
  lib,
  requireFile,
}:

let
  pname = "typebeat";
  version = "2026.1217.2";
  src = requireFile {
    name = "typebeat-linux.AppImage";
    hash = "sha256-CDzu+3RtulrQ56mmYdp4jfJCi1uMujG3vyWt3Z308Ek=";
    message = ''
      Import the type!beat ${version} AppImage with:
        nix-store --add-fixed sha256 /path/to/typebeat-linux.AppImage
    '';
  };
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraPkgs = pkgs: [ pkgs.icu ];

  # uv's managed Python needs the host trust store to download the models.
  profile = ''
    export SSL_CERT_FILE="''${SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}"
  '';

  # The installer copies these files with their source modes. Store files are
  # read-only, which makes the next install attempt fail when it tries to overwrite them.
  extraPreBwrapCmds = ''
    component="${contents}/usr/bin/lyriclab"
    gameData="''${XDG_DATA_HOME:-$HOME/.local/share}/typebeat"
    componentMount=(--tmpfs "$component")
    for script in "$component"/*; do
      name="''${script##*/}"
      exec {fd}<"$script"
      componentMount+=(--perms 0644 --file "$fd" "$script")
      for install in lyriclab demucs; do
        previous="$gameData/$install/$name"
        if [[ -f "$previous" && ! -L "$previous" && ! -w "$previous" ]]; then
          "${coreutils}/bin/chmod" u+w "$previous"
        fi
      done
    done
    componentMount+=(--remount-ro "$component")
  '';

  extraBwrapArgs = [ ''"''${componentMount[@]}"'' ];

  extraInstallCommands = ''
    install -Dm644 ${contents}/typebeat.desktop "$out/share/applications/typebeat.desktop"
    substituteInPlace "$out/share/applications/typebeat.desktop" \
      --replace-fail 'Exec=type!beat' 'Exec=typebeat' \
      --replace-fail 'Categories=Utility;' 'Categories=Game;'
    cp -r ${contents}/usr/share/icons "$out/share/"
  '';

  meta = {
    description = "Lyric typing rhythm game based on osu!lazer";
    homepage = "https://typebeat.sh/";
    platforms = [ "x86_64-linux" ];
    license = with lib.licenses; [
      mit
      unfreeRedistributable # Bundled BASS audio libraries
    ];
    mainProgram = "typebeat";
  };
}
