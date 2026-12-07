# The Vicinae extension (extensions/vicinae): Search Notes, built by vici into the folder Vicinae
# loads as ~/.local/share/vicinae/extensions/noren-notes. Its icon is noren's.
{
  lib,
  buildNpmPackage,
  librsvg,
  version,
}:
buildNpmPackage {
  pname = "noren-vicinae-notes";
  inherit version;

  src = lib.fileset.toSource {
    root = ../extensions/vicinae;
    fileset = lib.fileset.unions [
      ../extensions/vicinae/package.json
      ../extensions/vicinae/package-lock.json
      ../extensions/vicinae/tsconfig.json
      ../extensions/vicinae/src
    ];
  };

  npmDepsHash = "sha256-tNhS/eaviLTnxQkU0ET/8oibe8B0uSjaLqft2wiKLCg=";

  nativeBuildInputs = [ librsvg ];

  preBuild = ''
    mkdir -p assets
    rsvg-convert -w 512 -h 512 ${../assets/icon.svg} -o assets/icon.png
  '';

  installPhase = ''
    runHook preInstall
    cp -R dist $out
    runHook postInstall
  '';
}
