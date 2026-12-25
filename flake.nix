{
  description = "Tabulated list directory editor for Emacs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The house Emacs package build, ERT run, lint gate and formatter.
    common.url = "github:nagy/common";
  };

  outputs =
    inputs@{
      flake-parts,
      treefmt-nix,
      common,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        treefmt-nix.flakeModule
        common.flakeModules.treefmt
        common.flakeModules.emacs
      ];

      # The tree-sitter grammars the suite loads are ELF libraries, so every
      # output stays tied to the platform it was built on.
      systems = [ "x86_64-linux" ];

      perSystem =
        { pkgs, config, ... }:
        let
          tree-sitter-blood = pkgs.tree-sitter.buildGrammar {
            language = "blood";
            version = "0-unstable-2026-12-22";
            src = pkgs.fetchFromGitHub {
              owner = "anomalyco";
              repo = "tree-sitter-blood";
              rev = "53868306130cb4039580b2d12bf9d57684f93ab8";
              hash = "sha256-5QUow1++wPsIuoDDuCIO/WQfLENPzgGqlgAFRE8BxIc=";
            };
          };
        in
        {
          # Version, description, licence, homepage and maintainers come from
          # the header of tired.el.  The ERT suite runs inside the package
          # build, and the package is also `checks.tired', which is what
          # `nix flake check' gates.
          nagy.emacs = {
            enable = true;
            src = ./.;
            name = "tired";

            # Both are for the build and the suite alone: the package declares
            # no dependency, and a user runs whatever grammars their Emacs
            # already carries.  Evil has to byte-compile tired-evil.el and the
            # suite tests its key bindings; a handler whose grammar is missing
            # returns no sections, so the grammar is what keeps the Rust, Blood,
            # Go, Markdown, Python and TOML tests from skipping.  The
            # aggregated form is the only one a wrapped Emacs can see.
            buildRequires = [
              pkgs.emacsPackages.evil
              (pkgs.emacsPackages.treesit-grammars.with-grammars (grammars: [
                grammars.tree-sitter-rust
                grammars.tree-sitter-go
                grammars.tree-sitter-markdown
                grammars.tree-sitter-markdown-inline
                grammars.tree-sitter-python
                grammars.tree-sitter-toml
                tree-sitter-blood
              ]))
            ];

            # The archive tests compress fixtures with gzip and zstd, and the
            # PMTiles tests guard a gzip stream, so both tools are on `PATH`
            # for `checkPhase` and nowhere else.
            checkInputs = [
              pkgs.gzip
              pkgs.zstd
            ];

            # ERT only loads the suites, so the warning-free bar over them
            # needs the compile step.
            tests.byteCompile = true;

            # The shell is where a human runs one suite by hand; the grammars
            # and evil arrive through `buildRequires'.
            devShell.extraPackages = [
              pkgs.git
              pkgs.gzip
              pkgs.zstd
            ];
          };

          # relint reads regexps, which neither package-lint nor checkdoc
          # looks at.  It is a third program rather than a third checkdoc, so
          # it stays outside the part's lint gate.
          checks.relint =
            pkgs.runCommandLocal "tired-relint"
              {
                nativeBuildInputs = [
                  (pkgs.emacsPackages.emacsWithPackages (packages: [ packages.relint ]))
                  # Gives Emacs a writable HOME, so no check shares `~/.emacs.d`
                  # with another one.
                  pkgs.writableTmpDirAsHomeHook
                ];
                src = config.packages.tired.src;
                meta.description = "tired relint check";
              }
              ''
                # `src' may be pre-filtered, so copy the whole tree rather than
                # the files a build would have staged.
                cp -r "$src"/. .

                # relint reads one file per run and prints a line per finding.
                # It exits 0 either way, so gate on output.
                for file in *.el test/*.el; do
                  report=$(emacs --batch -l relint \
                    --eval "(relint-file \"$file\")" 2>&1)
                  if [ -n "$report" ]; then printf '%s\n' "$report"; exit 1; fi
                done
                touch $out
              '';
        };
    };
}
