# The notes panel's page (notes/): index.html, notes.js (CodeMirror with vim keys, bundled by
# esbuild from the locked npm packages) and LICENSES.txt, the license of every bundled package.
# package.nix puts them in Contents/Resources/Notes.
{
  lib,
  buildNpmPackage,
  version,
}:
buildNpmPackage {
  pname = "noren-notes";
  inherit version;

  src = lib.fileset.toSource {
    root = ../notes;
    fileset = lib.fileset.unions [
      ../notes/package.json
      ../notes/package-lock.json
      ../notes/main.js
      ../notes/licenses.mjs
      ../notes/index.html
    ];
  };

  npmDepsHash = "sha256-kb+x2Ivq2KpVMmehjvzYxUt9bW/h+HrWOY0XMZdWBhY=";

  preBuild = "mkdir -p dist";

  installPhase = ''
    runHook preInstall
    install -Dm644 index.html $out/index.html
    install -Dm644 dist/notes.js $out/notes.js
    install -Dm644 dist/LICENSES.txt $out/LICENSES.txt
    runHook postInstall
  '';
}
