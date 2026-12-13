#!/bin/sh
# SUDO_ASKPASS helper: brew runs `sudo -A` when a cask needs root, and sudo runs this to get the password.
# It asks the running app over its private socket (Sources/HomebrewManager/Sudo.swift), which shows the
# password sheet the first time in a brew action and keeps the password in memory until that action ends.
# Prints the password for sudo; exits non-zero when cancelled so sudo (and brew) stop.
[ -S "$HOMEBREW_MANAGER_ASKPASS_SOCKET" ] || exit 1
pw=$(/usr/bin/nc -d -U "$HOMEBREW_MANAGER_ASKPASS_SOCKET") || exit 1
[ -n "$pw" ] || exit 1
printf '%s\n' "$pw"
