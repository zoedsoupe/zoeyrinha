{
  pkgs,
  lib,
  custom-config,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = custom-config.zsh;

  # fancy: oh-my-zsh + the nyxvamp antidote theme. devHelpers: the `dev`
  # tmux/editor/repl function. both default on for a workstation, off for a
  # bare server shell.
  fancy = cfg.fancy or true;
in {
  options.zsh = {
    enable = mkEnableOption "Enables ZSH config";
    sessionVariables = mkOption {
      description = "Set up environment variables";
      type = types.nullOr types.attrs;
    };
    profileExtra = mkOption {
      description = "Extra config to go on .zprofile";
      type = types.str;
      default = "";
    };
    fancy = mkOption {
      description = "Enable oh-my-zsh and the nyxvamp antidote theme.";
      type = types.bool;
      default = true;
    };
    devHelpers = mkOption {
      description = "Install the `dev` tmux/editor/repl helper.";
      type = types.bool;
      default = true;
    };
  };

  config = mkIf cfg.enable {
    programs.zsh = {
      inherit (cfg) enable sessionVariables profileExtra;
      initContent = ''
        PROMPT="$\{PROMPT\}"$'\n'
        ${pkgs.any-nix-shell}/bin/any-nix-shell zsh --info-right | source /dev/stdin
      '';
      autosuggestion.enable = true;
      enableCompletion = true;
      syntaxHighlighting.enable = true;
      enableVteIntegration = true;
      autocd = true;
      oh-my-zsh = {
        enable = fancy;
      };
      # nyxvamp-veil, matching the starship/ghostty/helix palettes. the old
      # catppuccin zsh theme conflicted with those; `theme` in custom.nix is gone.
      antidote = {
        enable = fancy;
        plugins = [
          "nyxvamp-theme/zsh path:nyxvamp-veil.zsh"
        ];
      };
      history =
        {
          expireDuplicatesFirst = true;
          extended = true;
          ignoreAllDups = true;
          ignoreDups = true;
          ignoreSpace = true;
        }
        // (cfg.history or {});
    };
  };
}
