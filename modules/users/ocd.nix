{
  pkgs,
  lib,
  custom-config,
  ...
}: let
  inherit (lib) mkEnableOption mkIf;
  cfg = custom-config.ocd;
  ocd = pkgs.rustPlatform.buildRustPackage rec {
    pname = "ocd";
    version = "0.5.2";

    src = pkgs.fetchFromGitHub {
      owner = "sphinxid";
      repo = "ocd";
      rev = "v${version}";
      hash = "sha256-6TjWBJBHxgeWszizsLrXTKXiqGaSGy6MQ6X/zWGCkAU=";
    };

    cargoHash = "sha256-s6wH5P7MTqNFsqwmaxFqViLwwvo/K1sqiWNquoOLEHg=";
    cargoBuildFlags = ["--package" pname];

    OCD_BUILD_VERSION = "${version}+416cece";

    doCheck = false;

    meta = {
      description = "OpenCode rewritten in Rust";
      homepage = "https://github.com/sphinxid/ocd";
      license = lib.licenses.mit;
      mainProgram = "ocd";
      platforms = lib.platforms.unix;
    };
  };
in {
  options.ocd.enable = mkEnableOption "Enables ocd";

  config = mkIf cfg.enable {
    home.packages = [ocd];
  };
}
