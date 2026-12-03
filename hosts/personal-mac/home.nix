{pkgs, ai-memory, ...}: {
  home.stateVersion = "22.11";
  home.homeDirectory = "/Users/zoedsoupe";

  programs = {
    home-manager.enable = true;
    command-not-found.enable = false;
  };

  home.packages = with pkgs; [
    ai-memory
    (pkgs.beam-overlay.mkToolchain {
      elixir.version = "1.20.5";
      erlang-otp.version = "29";
    })
    go
    quint

    wakatime-cli
    pinentry_mac

    gnupg

    # tools
    atuin
    bat
    felix-fm
    chafa
    eza # exa fork
    fd
    silver-searcher
    pass
    jq
    flyctl
    ngrok
    git-filter-repo
    just
    glow
    wakatime-cli
    postgresql

    # others
    any-nix-shell

    # audio & video
    ffmpeg
    whisper-cpp
  ];
}
