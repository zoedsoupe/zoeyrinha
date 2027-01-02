{
  description = "Zoey's personal config, aka dotfiles";

  inputs = {
    nixpkgs.url = "flake:nixpkgs/nixpkgs-26.11";
    nixos.url = "flake:nixpkgs/nixos-26.11";
    unstable.url = "flake:nixpkgs/nixpkgs-unstable";

    ai-memory.url = "github:akitaonrails/ai-memory";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia-shell = {
      url = "github:noctalia-dev/noctalia-shell";
      inputs.nixpkgs.follows = "nixos";
    };

    beam-overlay.url = "github:zeeetech/beam-overlay";

    # declarative disk partitioning, consumed by nixos-anywhere to provision
    # the eveo vps (debian -> nixos)
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixos";
    };

    pesque = {
      url = "github:zeeetech/pesque";
      inputs.nixpkgs.follows = "nixos";
      inputs.beam-overlay.follows = "beam-overlay";
    };

    taina = {
      url = "github:taina-labs/taina";
      inputs.nixpkgs.follows = "nixos";
      inputs.beam-overlay.follows = "beam-overlay";
    };

    # tangled ships the knot-rs NixOS module (services.tangled.knot-rs), so the
    # knot runs native like pesque and taina, not the docker image. pinned by DID
    # (the repo's stable identity) rather than its handle.
    tangled = {
      url = "git+https://tangled.org/did:plc:j5hmlfdrwkvtxm7cjmu7j2is";
      inputs.nixpkgs.follows = "nixos";
    };

    zoeyrinha-web = {
      url = "github:zoedsoupe/zoeyrinha-web";
      inputs.nixpkgs.follows = "nixos";
      inputs.beam-overlay.follows = "beam-overlay";
    };

    varanda = {
      url = "github:zoedsoupe/varanda";
      flake = false;
    };
    pitaco = {
      url = "github:zoedsoupe/pitaco";
      flake = false;
    };

    paintbox = {
      url = "github:zoedsoupe/paintbox";
      flake = false;
    };

    quintal = {
      url = "github:zoedsoupe/quintal";
      inputs.nixpkgs.follows = "nixos";
      inputs.beam-overlay.follows = "beam-overlay";
    };

    arquivo-jhene = {
      url = "github:zoedsoupe/arquivo-jhene";
      inputs.nixpkgs.follows = "nixos";
    };

    wakatime-ls = {
      url = "github:mrnossiom/wakatime-ls";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    darwin = {
      url = "github:lnl7/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager?ref=release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    envoluntary = {
      url = "github:dfrankland/envoluntary";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    expert-lsp.url = "github:elixir-lang/expert";

    # colorize hex colors on helix (lsp)
    uwu-colors.url = "github:q60/uwu_colors";

    # nyxvamp themes
    ghostty-themes = {
      url = "github:nyxvamp-theme/ghostty";
      flake = false;
    };

    helix-themes = {
      url = "github:nyxvamp-theme/helix";
      flake = false;
    };

    bat-themes = {
      url = "github:nyxvamp-theme/bat";
      flake = false;
    };

    starship-themes = {
      url = "github:nyxvamp-theme/starship";
      flake = false;
    };
  };

  outputs = {nixpkgs, ...} @ inputs: let
    lib = import ./lib inputs;
    inherit (lib) mkDarwin mkHost mkISO;
  in {
    darwinConfigurations = {
      zoedsoupe-mac = mkDarwin {
        host = "personal-mac";
      };
    };

    nixosConfigurations = {
      minimal-iso = mkISO {
        system = "x86_64-linux";
      };

      yby-iso = mkISO {
        system = "x86_64-linux";
        host = "yby";
      };

      yby = mkHost {
        host = "yby";
      };

      eveo = mkHost {
        host = "eveo";
      };
    };

    devShells.aarch64-darwin.default = let
      pkgs = lib.make-pkgs {
        system = "aarch64-darwin";
        source = nixpkgs;
      };
    in
      pkgs.mkShell {
        name = "zoeyrinha";
        packages = with pkgs; [
          age
          alejandra
          sops
          ssh-to-age
        ];
        shellHook = ''
          if [[ -r "$HOME/.config/sops/age/keys.txt" ]]; then
            export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
          fi
        '';
      };
  };
}
