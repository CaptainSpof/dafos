{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  dbus,
  libglvnd,
  vulkan-loader,
  wayland,
  libxkbcommon,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  libxrandr,
  ...
}:

# Prebuilt upstream tarball (parametric CAD; also an MCP server for Claude).
stdenv.mkDerivation rec {
  pname = "solidcraft";
  version = "0.68.0";

  src = fetchurl {
    url = "https://github.com/tangency-labs/solidcraft/releases/download/v${version}/solidcraft-${version}-linux-x86_64.tar.gz";
    hash = "sha256-uFZDvxsjwu24ElRKunZO5x9vtEZYOvj0Ok0O5DcI56c=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    alsa-lib
  ];

  # dlopen()ed at runtime, so autoPatchelf cannot see them.
  runtimeDependencies = [
    dbus.lib
    libglvnd
    vulkan-loader
    wayland
    libxkbcommon
    libx11
    libxcb
    libxcursor
    libxi
    libxrandr
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin share $out/
    runHook postInstall
  '';

  postFixup = ''
    wrapProgram $out/bin/solidcraft --set-default SOLIDCRAFT_SKIP_LIB_CHECK 1
    # Forces XWayland: the winit Wayland path is not wanted here.
    wrapProgram $out/bin/solidcraft --unset WAYLAND_DISPLAY
  '';

  meta = {
    description = "Parametric 3D CAD app with an MCP server";
    homepage = "https://github.com/tangency-labs/solidcraft";
    platforms = [ "x86_64-linux" ];
    mainProgram = "solidcraft";
    license = lib.licenses.unfree;
  };
}
