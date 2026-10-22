#!/bin/bash
set -e

apt install -y sl

add-apt-repository ppa:neovim-ppa/stable -y
apt install neovim -y

snap install hello-world

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow ssh
ufw --force enable

dpkg -s sl
dpkg -s neovim
snap list
ufw status
