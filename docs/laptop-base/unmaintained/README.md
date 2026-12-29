# Parked laptop modules

This directory holds `desktop-mic.nix`, a PipeWire Pulse compatibility snippet that exposes the monitor of an audio output as a virtual microphone source. It is not imported by `laptop-base/default.nix`.

The module currently hard-codes the sink name `alsa_output.pci-0000_00_1f.3.analog-stereo`. That name is machine-specific; the virtual source will not work if the sink is absent or named differently. Before reviving the module, identify the correct sink, replace the hard-coded value or make it a host option, and test the resulting source with the applications that need it.

The active laptop layer already enables PipeWire and Pulse compatibility. See the [laptop README.md](../README.md) and the [parked Home Manager README.md](../home-manager/unmaintained/README.md) for the other inactive laptop modules.