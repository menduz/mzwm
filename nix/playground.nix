# The playground of kwm: the page (playground/) with the WebAssembly of the
# Zig of kwm (`zig build playground`, src/playground/) and assets.js (the
# Terminus fonts and the GTK themes, playground/gen-assets.py). Open
# $out/index.html in a browser, or serve the directory.
#
# `kwm` is the package of kwm: the playground builds from its source with
# its compiler and its Zig dependencies (the build graph of build.zig asks
# pkg-config for wayland-scanner, as for kwm).
{
  lib,
  stdenv,
  kwm,
  python3,
  terminus_font,
  # The packages of win-classic-theme: the themes of the page.
  themes,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "kwm-playground";
  inherit (kwm) version src deps buildInputs;
  strictDeps = true;

  nativeBuildInputs = kwm.nativeBuildInputs ++ [ python3 ];

  # `zig build playground-install`: the page and its wasm in
  # share/kwm/playground of the prefix. Only that step: kwm itself is not
  # built here.
  zigBuildFlags = [
    "playground-install"
    "--system"
    "${finalAttrs.deps}"
    "-Dversion-string=${finalAttrs.version}"
    "-Dkwim=true"
    "-Dtray=true"
    "-Doverlay=true"
  ];

  # The tests of kwm ran in the package of kwm.
  doCheck = false;

  postInstall = ''
    mkdir -p "$out"
    mv "$out/share/kwm/playground/"* "$out/"
    rm -r "$out/share"
    python3 -I ${../playground/gen-assets.py} \
      --fonts ${terminus_font}/share/fonts/terminus \
      ${lib.concatMapStringsSep " " (theme: "--themes ${theme}/share/themes") themes} \
      --out "$out/assets.js"
  '';

  meta = {
    description = "The look of kwm in a browser, drawn by the Zig of kwm";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
  };
})
