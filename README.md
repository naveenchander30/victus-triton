<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
  <img src="assets/logo-light.svg" height="80" alt="victus-triton">
</picture>

# Fix quiet HP Victus speakers on Linux

Are your HP Victus speakers much quieter on Linux than on Windows? This makes them
louder, with an equalizer and limiters that run inside PipeWire. One command, no
kernel patch, no app to keep open.

```sh
curl -fsSL https://raw.githubusercontent.com/naveenchander30/victus-triton/main/install.sh | sh
```

| Sound | Louder than plain Linux by |
|---|---|
| Speech | about 9 dB |
| Music at streaming level | about 9 dB |
| Songs that are already loud | about 3 dB |

Made and measured on the **HP Victus 15-fa1066TX** (15-fa1xxx series, board 8BB1,
Realtek ALC245). To see what you have:

```sh
cat /sys/class/dmi/id/product_name /sys/class/dmi/id/board_name
```

Other Victus 15 and Victus 16 models (15-fa0, 15-fa2, 15-fb, 16-d, 16-r, 16-s) often
have the same sound chip. It installs there too, but I have not measured them, so
expect to [adjust it](#adjust-it) by ear.

## Install

Run this as your normal user, without sudo:

```sh
curl -fsSL https://raw.githubusercontent.com/naveenchander30/victus-triton/main/install.sh | sh
```

Or read the script first and then run it:

```sh
git clone https://github.com/naveenchander30/victus-triton
cd victus-triton
./install.sh
```

It finds out your distribution, laptop and speakers, and sets up what fits them. If
the limiter is missing, it shows the command that installs it and asks first.

The tuning is on right away and stays on after a restart. **Triton Speakers** takes
the place of the plain speakers in your list of outputs, so you can't pick the quiet
ones by accident. The microphone, headphones, HDMI and Bluetooth are not touched.

**Start at medium volume**, and turn it down if you hear buzzing.

| To | Run |
|---|---|
| switch it off | `./install.sh --off` |
| switch it on again | `./install.sh --on` |
| remove it | `./install.sh --remove` |
| give it another name | `NAME="My speakers" ./install.sh` |

Without a copy of the script, put the option at the end of the one-line command:
`curl … | sh -s -- --off`

### Low, medium or high

The boost has three levels, 2 dB apart. It starts at medium. You can change it while
something is playing, and it stays that way:

```sh
triton high     # or: triton low, triton medium
```

`triton` alone shows the current one. If loud scenes crackle, go one level down. If the
command is not found, use `~/.local/bin/triton`.

### Notes for some systems

- **Ubuntu 24.04, Debian 12 and relatives:** their WirePlumber (0.4) can't hide the
  plain speakers, so both are in the list. Keep the plain ones at full volume and use
  Triton Speakers. Headphones take over by themselves when you plug them in.
- **GNOME:** its settings still show the plain "Speaker" next to Triton Speakers.
- **NixOS, Silverblue, Bazzite:** the limiter can't be installed on the fly there. The
  script tells you what to add.
- **Alpine:** the limiter is not packaged. Build swh-plugins, then run
  `LIMITER=<path to fast_lookahead_limiter_1913.so> ./install.sh`.
- **Wrong output picked?** List them with `pw-cli ls Node | grep alsa_output`, then run
  `SPEAKER=<name> ./install.sh`.
- **PulseAudio without PipeWire** is not supported.

## Adjust it

For the loudness, use `triton low` or `triton high`. For the tone, edit
`~/.config/wireplumber/wireplumber.conf.d/victus-triton.conf`, then run
`systemctl --user restart wireplumber`.

| If it sounds | Change |
|---|---|
| thin | the gain of `body_l` and `body_r` up to 6 |
| sharp | the gain of `voice_l` and `voice_r` down to 0 |

With WirePlumber 0.4, the file is `~/.config/pipewire/victus-triton.conf` and the
service to restart is `victus-triton`.

## Why the speakers are quiet on Linux

Nothing is broken. Linux sends the sound to the speakers as it is, and that is quiet on
speakers this small. Windows most likely processes it first: it lifts the range they
can play and holds back the peaks, so that everything else can be turned up. HP
advertises "Audio by B&O" on these laptops, and that software only exists for Windows.

What I found on the 15-fa1066TX:

- **No volume is held back.** At 100 %, the sound chip and every mixer stage are at
  their maximum.
- **No driver is missing.** Some HP laptops have separate amplifier chips that need a
  kernel fix. Here the ALC245 drives both speakers directly, and Linux switches both on.
- **Windows treats these speakers specially.** HP's driver has a speaker protection file
  for board 8BB1 with temperature limits, which makes sense if it pushes them hard.
- **A sibling gets a big boost on Windows.** The profile that
  [dtsx-linux-port](https://github.com/saksham1059/dtsx-linux-port) decoded for the
  Victus 15-fa2 raises most of the range by 5 to 12 dB.

That this processing is the whole difference is my conclusion, not a measurement. I
have not recorded both systems with a microphone.

If you compare them yourself, do it at 100 %. At 50 %, PipeWire turns the sound down by
18 dB and
[Windows by about 10 dB](https://learn.microsoft.com/en-us/answers/questions/1252281/how-to-calculate-the-speakers-volume-scale-based-o).

**Is the strip above the keyboard a third speaker?** No, although some reviews say so.
Photos of an
[opened 15-fa1](https://www.notebookcheck.net/HP-Victus-15-gaming-laptop-with-Raptor-Lake-and-Ada-Lovelace-in-review.799677.0.html)
show two speakers, both on the underside near the front corners.

## How it works

```
                                    +-> low    louder, limit -+
apps -> volume -> remove -> shape --+-> middle louder, limit -+-> louder, limit -> speakers
                  deep bass         +-> high   louder, limit -+
```

1. **Remove deep bass.** Below 150 Hz these speakers play almost nothing, but it uses up
   most of the room for loudness.
2. **Shape the rest.** A little more body at 280 Hz and clearer voices at 3 kHz.
3. **Split it into three bands**, at 600 Hz and 3.5 kHz. Each has its own limiter, so a
   drum does not push the voices down.
4. **Join them and turn that up.** A last limiter looks ahead and stops every peak at
   -3 dB, so it never clips and small speakers are not pushed to the edge. The levels
   low and high move this step by 2 dB.

The volume control comes first, so a lower volume is also less squashed.

## How I measured it

I first looked for a fault in the mixer, the chip's registers, the kernel source and
HP's Windows driver. There was none, which left processing. Then I ran speech and music
through different tunings and compared two things: the loudness (EBU R128, without
anything below 250 Hz, to imitate small speakers) and the power the speakers get.

The first version had a single limiter. More gain hardly helped, because bass peaks held
back everything else. Three bands and less bass made songs 3 dB louder without more
power.

| Recording | Loudness | Strongest half second |
|---|---|---|
| Speech (computer voice) | +9.1 dB | -21.9 → -14.7 dB |
| Song at streaming level (-14 LUFS) | +9.2 dB | -16.4 → -12.7 dB |
| The same song as released (-7.7 LUFS) | +3.2 dB | -10.1 → -12.5 dB |

At its strongest, that is about 2 dB less than the loud song sends to the speakers
without the tuning. They do work close to that level more often, because everything is
loud now. Steady tones come out with 0.2 % distortion.

These are for medium. An earlier version was 2 to 3 dB louder and crackled in loud movie
scenes above half volume. A recording of the signal had no gaps and no clipping, but its
bass peaks were 9 dB stronger than in the film itself. So the loudness went down by 2 dB,
and the limits for bass and for the loudest moments went down further. With these values
the same film is clean at 65 % volume. I have not judged low and high by ear yet.

**What is not covered:** these numbers come from the signal, not from a microphone. HP's
driver watches the temperature of the speakers and this does not.

Reports and better values are welcome. Please include your model and board number.

## Test

```sh
python3 test.py
```

It is silent and leaves your setup alone: it runs `install.sh` in a private PipeWire
with dummy outputs. It checks the loudness and its three levels, clipping, the list of
outputs, that headphones and microphone stay as they are, and off, on and remove. It
needs numpy.

This version passes on Fedora 44, on the laptop itself. The one before it, which differs
only in three values, also passed in containers with Debian 12 and Debian 13. The first
version also passed in containers with Ubuntu 24.04, Arch Linux and openSUSE Tumbleweed,
and those runs still have to be repeated. Installing the limiter with `dnf`, `xbps`,
`emerge` and `eopkg` is not tested yet.

## License

[Apache License 2.0](LICENSE), copyright 2026 naveenchander30.

Triton is the Greek sea god whose conch shell was so loud that it scared the giants
away. The logo is that shell, drawn as sound bars that go from quiet to loud.
