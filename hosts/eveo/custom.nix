{pkgs, ...}: {
  bat.enable = true;
  direnv.enable = false;
  fzf.enable = false;
  tmux.enable = true;
  gh.enable = false;
  ocd.enable = false;
  xplr.enable = false;
  zoxide.enable = true;
  ghostty.enable = false;
  envoluntary.enable = false;
  starship.enable = true;
  helix.enable = false;
  git.enable = true;

  zsh = {
    enable = true;
    fancy = false;
    devHelpers = false;
    profileExtra = ''
      eval "$(atuin init zsh)"
      alias ls='eza'
    '';
    history = {
      ignorePatterns = ["git commit -m *" "mkdir *"];
    };
    sessionVariables = {
      EDITOR = "${pkgs.vim}/bin/vim";
    };
  };
}
