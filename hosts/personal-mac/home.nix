{
  ai-memory,
  config,
  pkgs,
  ...
}: {
  home.stateVersion = "22.11";
  home.homeDirectory = "/Users/zoedsoupe";
  home.sessionVariables.SOPS_AGE_KEY_FILE = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

  programs = {
    home-manager.enable = true;
    command-not-found.enable = false;
  };

  sops = {
    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    secrets.shell = {
      sopsFile = ../../secrets/personal-mac/shell.env;
      format = "dotenv";
      key = "";
    };
  };

  # sops decrypts at activation/login, after nix evaluation. source the file
  # instead of using home.sessionVariables, which would put values in the store.
  programs.zsh.profileExtra = ''
    if [[ -r "${config.sops.secrets.shell.path}" ]]; then
      set -a
      source "${config.sops.secrets.shell.path}"
      set +a
    fi
  '';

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
