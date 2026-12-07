{
  lib,
  appimageTools,
  fetchurl,
  ...
}:

let
  pname = "snapmaker-orca";
  version = "2.4.2";

  src = fetchurl {
    url = "https://github.com/Snapmaker/OrcaSlicer/releases/download/v${version}/Snapmaker_Orca_Linux_ubuntu_2404_V${version}.AppImage";
    hash = "sha256-qgoP1gP4BwkR7dY0ba/DiNr3Xh0/4Iz/j4yRDjbwe1g=";
  };

  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # Without it, every first launch asks which CA bundle to use.
  profile = "export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt";

  # Libraries the Ubuntu 24.04 build expects from the host.
  extraPkgs = pkgs: [
    pkgs.webkitgtk_4_1
  ];

  # Its data dir is ~/.config/Snapmaker_Orca, apart from orca-slicer's.
  # The desktop file keeps upstream's name: it is the Wayland app id.
  extraInstallCommands = ''
    install -Dm644 ${contents}/Snapmaker_Orca.desktop $out/share/applications/Snapmaker_Orca.desktop
    substituteInPlace $out/share/applications/Snapmaker_Orca.desktop \
      --replace-fail "Name=Snapmaker_Orca" "Name=Snapmaker Orca" \
      --replace-fail "Exec=AppRun %F" "Exec=${pname} %F" \
      --replace-fail "Icon=Snapmaker_Orca" "Icon=${pname}"
    install -Dm644 ${contents}/Snapmaker_Orca.png $out/share/icons/hicolor/192x192/apps/${pname}.png
  '';

  meta = {
    description = "Snapmaker's fork of OrcaSlicer";
    homepage = "https://github.com/Snapmaker/OrcaSlicer";
    license = lib.licenses.agpl3Only;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = pname;
  };
}
