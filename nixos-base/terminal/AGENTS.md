# System-wide terminal tools

`nixos-base/terminal/` configures command-line tools and aliases for the system's users. These are NixOS settings, not Home Manager modules.

The active profile installs Bat, eza, Fish, Micro, wl-clipboard, tealdeer, Yazi, ripgrep, btop, and trash-cli. It also enables nix-index and the `comma` helper.

## Shell defaults

Fish is the default user shell. Its greeting runs `uuidgen -r` and prints the date; its interactive hooks show command start/end times and elapsed duration. Ensure `uuidgen` is available on the host if the greeting fails.

The profile sets Micro as `EDITOR` and disables Nano. System shell aliases include:

- `cat` → `bat -p`
- `ls`, `ll`, and `lt` → eza listings
- `clear` → `clear && date`

Review these aliases if scripts or users expect the conventional commands; normal non-interactive scripts do not use interactive aliases.

## Trash cleanup

The `trash-empty` systemd timer runs persistently on the second day of odd-numbered months by default. It removes items older than 56 days from all users' trash. Override `myOpt.trash-empty.frequency` or `myOpt.trash-empty.age` to change that policy.

The `comma` integration can locate and run commands from nixpkgs. Consider whether that convenience is appropriate on restricted or production hosts. See the [shared-system AGENTS.md](../AGENTS.md) and the [Home Manager guide](../../laptop-base/home-manager/AGENTS.md) for related tools.