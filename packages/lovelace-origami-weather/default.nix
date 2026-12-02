{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation rec {
  pname = "lovelace-origami-weather";
  version = "1.7";

  src = fetchFromGitHub {
    owner = "hazymorning";
    repo = "origami_weather";
    rev = "V${version}";
    hash = "sha256-ZkCge2YfVdLRVZWYD+5YxE5akHrwFviJDu/ZVblLQuk=";
  };

  dontBuild = true;

  # Since 1.7 dist/ holds the entry plus chunks it import()s relatively (the
  # editor, layouts, images) and the diorama pictures, so all of it is
  # installed. It keeps its subdir so the registered resource URL does not
  # change.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/origami-weather
    cp -r dist/. $out/origami-weather/

    runHook postInstall
  '';

  passthru.entrypoint = "origami-weather/origami-weather.js";

  meta = {
    description = "Animated weather card for the Origami Home Assistant dashboard";
    homepage = "https://github.com/hazymorning/origami_weather";
    license = lib.licenses.gpl3Only;
  };
}
