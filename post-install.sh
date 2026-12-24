#!/usr/bin/env bash
# INFO:  script for cachyos post install app
set -Eeuo pipefail
echo "=========================================="
echo "          cachy post install script"
echo "=========================================="

# INFO: install packages
sudo pacman -S paru
paru -S upd72020x-fw aic94xx-firmware wd719x-firmware
sudo pacman -S brave-origin-bin git gimp python-pipx python-pip neovim uv nodejs npm rustup yarn curl mtr tree nmap ripgrep zsh-autocomplete  zsh-autosuggestions  zsh-history-substring-search  zsh-syntax-highlighting zsh-completions krita kseexpr kimageformats python-pyqt6 steam discord ttf-cascadia-mono-nerd  ttf-noto-nerd  noto-fonts-cjk noto-fonts-emoji
paru -S fzf-tab-git visual-studio-code-bin
pipx install --backend=pip yewtube
git clone --depth 1 https://github.com/squeakflux/neovim-dotfiles.git ~/.config/nvim && nvim

# INFO: download,install and configure unbound dns server
curl https://raw.githubusercontent.com/squeakflux/scripts/refs/heads/master/unbound-autoconfig.sh -o unbound-autoconfig.sh
chmod +x unbound-autoconfig.sh
sudo ./unbound-autoconfig.sh
echo "nameserver 127.0.0.1" | sudo tee /etc/resolv.conf
sudo chattr +i /etc/resolv.conf

# INFO: download zsh config and set default shell 
curl -fL https://raw.githubusercontent.com/squeakflux/scripts/refs/heads/master/zshrc     -o  "$HOME/.zshrc"
chsh -s "$(command -v zsh)"
mkdir -p "${HOME}/.config/zsh"
zsh -c '
pipx ensurepath
mkdir -p "${HOME}/.npm-global"
npm config set prefix "${HOME}/.npm-global"
npm install -g better-commits
'
