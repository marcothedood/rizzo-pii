{
  description = "rizzo-pii: anonimizzazione locale e reversibile dei dati personali";

  # Ramo stabile, fissato dal flake.lock. Su nixos-unstable onnxruntime puo' non
  # compilare o mancare dalla cache binaria: prima di cambiare ramo, `nix flake check`.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: rec {
        default = rizzo-pii;
        rizzo-pii = pkgs.callPackage ./nix/package.nix { inherit models; };
        models = pkgs.callPackage ./nix/models.nix { };
      });

      # nix run . -- --port 8080
      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.rizzo-pii;
          meta.description = "Avvia l'app su http://127.0.0.1:5005";
        };
      });

      devShells = forAllSystems (
        pkgs:
        let
          inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) rizzo-pii models;
        in
        {
          default = pkgs.mkShellNoCC {
            packages = [
              (pkgs.python3.withPackages (ps: rizzo-pii.pythonDeps ps ++ [ ps.huggingface-hub ]))
            ];
            # Stessi modelli del pacchetto. Per provarne un altro basta esportare
            # la variabile prima di entrare nella shell, o cambiarla dentro.
            shellHook = ''
              export PII_MODEL_DIR="''${PII_MODEL_DIR:-${models.pii}}"
              export PII_OCR_MODELS="''${PII_OCR_MODELS:-${models.ocr}}"
              export ORT_DISABLE_TELEMETRY=1
            '';
          };
        }
      );

      checks = forAllSystems (
        pkgs:
        let
          inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) rizzo-pii;
        in
        {
          tests = pkgs.callPackage ./nix/tests.nix { inherit rizzo-pii; };
          smoke = pkgs.callPackage ./nix/smoke.nix { inherit rizzo-pii; };
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          module = pkgs.callPackage ./nix/module-test.nix {
            inherit rizzo-pii;
            module = self.nixosModules.default;
          };
        }
      );

      nixosModules.default = import ./nix/module.nix self;

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
