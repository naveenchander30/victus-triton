<img src="assets/icon.svg" width="64" height="64" alt="">

# victus-triton: fix quiet HP Victus speakers on Linux

Are the speakers of your HP Victus laptop much quieter on Linux than on Windows?
This makes them louder. It is a small equalizer and limiter for PipeWire that
sits in front of the built-in speakers. No kernel patch, no app to keep open, and
one command sets it up on any distribution that uses PipeWire.

| | |
|---|---|
| Made and measured on | **HP Victus 15-fa1066TX** (15-fa1xxx series) |
| Board | 8BB1 (`103c:8bb1`) |
| Sound chip | Realtek ALC245, driven by Intel SOF (`sof-hda-dsp`) |
| Speech gets | about 12 dB louder |
| Music at streaming level gets | about 11 dB louder |
| Already loud songs get | about 5 dB louder |

To see which one you have:

```sh
cat /sys/class/dmi/id/product_name /sys/class/dmi/id/board_name
```

Other Victus 15 and Victus 16 models (15-fa0, 15-fa2, 15-fb, 16-d, 16-r, 16-s)
often have the same ALC245 chip. It installs there too, but I have only measured the
model above, so expect to adjust it by ear.

## Install

One command, on any distribution:

```sh
curl -fsSL https://raw.githubusercontent.com/naveenchander30/victus-triton/main/install.sh | sh
```

Prefer to read it first?

```sh
git clone https://github.com/naveenchander30/victus-triton
cd victus-triton
./install.sh
```

The script looks at your system and sets up what fits it:

| It identifies | And then |
|---|---|
| Distribution | installs the limiter with `dnf`, `apt`, `pacman`, `zypper`, `xbps`, `emerge` or `eopkg`. It shows the command and asks first |
| Laptop and board | picks the values for it, and says if they were measured on your model |
| Speakers | finds the built-in ones, not HDMI or USB |
| WirePlumber version | puts the tuning in the place of the plain speakers, or next to them on older versions |

It is on right away and stays on after a restart. In your list of outputs,
**Triton Speakers** takes the place of the plain speakers, so you can't pick
the quiet ones by accident. The microphone, headphones, HDMI and Bluetooth are not
touched. For another name, run `NAME="My speakers" ./install.sh`.

Run it as your normal user, without sudo. Start at medium volume, and turn it down
if you hear buzzing. To switch it off, on again, or to remove it:

```sh
./install.sh --off
./install.sh --on
./install.sh --remove
```

Without a copy of the script, for example to switch it off:

```sh
curl -fsSL https://raw.githubusercontent.com/naveenchander30/victus-triton/main/install.sh | sh -s -- --off
```

- **Ubuntu 24.04, Debian 12 and their relatives** have an older WirePlumber (0.4) that
  can't hide the plain speakers. Both are in the list there. Keep the plain ones at
  full volume and use "Triton Speakers".
- **GNOME** builds its list from the sound card as well, so its settings still show the
  plain "Speaker" next to "Triton Speakers".
- **NixOS and read-only systems** such as Silverblue and Bazzite can't install the
  limiter on the fly. The script tells you what to add.
- **Alpine** does not package the limiter. If you build swh-plugins yourself, run
  `LIMITER=<path to fast_lookahead_limiter_1913.so> ./install.sh`.
- **If it picks the wrong output**, list them with `pw-cli ls Node | grep alsa_output`
  and run `SPEAKER=<name> ./install.sh`.
- **PulseAudio without PipeWire** is not supported.

## Adjust it

Edit `~/.config/wireplumber/wireplumber.conf.d/victus-triton.conf`, then run
`systemctl --user restart wireplumber`. With WirePlumber 0.4 the file is
`~/.config/pipewire/victus-triton.conf` and the service `victus-triton`.

| If it sounds | Change |
|---|---|
| Still too quiet | `Input gain (dB)` of `loudness` up to 10 |
| Squashed or tiring | `Input gain (dB)` of `loudness` down to 3 |
| Thin | the gain of `body_l` and `body_r` up to 6 |
| Sharp | the gain of `voice_l` and `voice_r` down to 0 |

## Why the speakers are quiet on Linux

Nothing is broken. Linux sends the plain sound to the speakers, and plain sound is
quiet on speakers this small. Windows most likely processes it first: it lifts the
range the speakers can play and squeezes the loud peaks, so that everything
else can be turned up. HP advertises "Audio by
B&O" on these laptops, and that software only exists for Windows.

What I found on the 15-fa1066TX:

- **No volume is being held back.** At 100 %, the sound chip and every mixer stage
  are at 0 dB, their maximum. There is no hidden control left to raise.
- **No amplifier is missing a driver.** Some HP laptops have separate amplifier
  chips that need a kernel fix. This one does not: the ALC245 drives the two
  speakers directly, and Linux switches both on.
- **The kernel has nothing more to offer.** Its entry for this board only makes the
  mute light work.
- **HP's Windows driver treats this board's speakers specially.** It contains a
  speaker protection file for board 8BB1, with temperature limits. That
  makes sense for a driver that pushes the speakers hard.
- **The Windows profile of a sibling is a big boost.** The one decoded for the
  Victus 15-fa2 by [dtsx-linux-port](https://github.com/saksham1059/dtsx-linux-port)
  raises most of the range by 5 to 12 dB and then compresses it.

The last step, that this processing is the whole difference, is a conclusion and
not a measurement. I have not recorded both systems with a microphone.

The volume sliders also differ. At 50 %, PipeWire turns the sound down by 18 dB, but
[Windows by about 10 dB](https://learn.microsoft.com/en-us/answers/questions/1252281/how-to-calculate-the-speakers-volume-scale-based-o).
Compare the two at 100 %.

### Is the strip above the keyboard a third speaker?

No, although it looks like one and some reviews say so. The Victus 15-fa1 has two
speakers, both on the underside near the front corners. Photos of an
[opened 15-fa1](https://www.notebookcheck.net/HP-Victus-15-gaming-laptop-with-Raptor-Lake-and-Ada-Lovelace-in-review.799677.0.html)
show two speakers and two speaker plugs. Linux is not leaving one out.

## How it works

```
                                    +-> low    louder, limit -+
apps -> volume -> remove -> shape --+-> middle louder, limit -+-> louder, limit -> speakers
                  deep bass         +-> high   louder, limit -+
```

1. **Remove what the speakers cannot play.** Bass below 150 Hz is hardly audible on
   them but uses up most of the room for loudness.
2. **Shape the rest.** A little more body at 280 Hz and clearer voices at 3 kHz.
3. **Split it into three bands**, below 600 Hz, up to 3.5 kHz and above. Each gets
   louder and has a limiter of its own, so a drum does not push the voices down.
4. **Put them together again and turn that up**, with a last limiter that looks ahead
   and catches every peak at -0.5 dB, so it never clips.

Quiet sound gets more than 20 dB, loud songs much less, because they are already
close to the most the chip can put out.

The volume control sits in front of all this, and the speakers themselves stay at
full volume. That way a lower volume is not only quieter but also less squashed. When
you switch the tuning off, the plain speakers get the volume you had set.

## How it was made

1. **Look for a fault first.** I checked the mixer, the chip's registers, the kernel
   source, the log and HP's Windows driver for anything that limits the volume or
   leaves a speaker off. There was none, which left processing.
2. **Try candidates on the same recordings.** I ran speech and music at different
   levels through each one, and measured the loudness (EBU R128) after a filter that imitates small speakers with nothing below 250 Hz.
3. **Watch the power as well.** Louder must not mean overheated, so I compared the
   strongest moment of each recording with what plain Linux already sends.
4. **Improve what holds it back.** The first version had one limiter for everything.
   More gain only added 0.3 dB to songs then, because the bass peaks held back
   the rest. Cutting the bass higher and limiting in three bands made songs 3 dB
   louder without more power.

| Recording | Heard | Strongest half second, before and after |
|---|---|---|
| Speech (computer voice) | +11.8 dB | -21.9 to -11.1 dB |
| Song at streaming level (-14 LUFS) | +11.0 dB | -16.4 to -9.7 dB |
| The same song as released (-7.7 LUFS) | +4.9 dB | -10.1 to -9.6 dB |

These are measured at the output of the running tuning at full volume. Steady tones
come out with 0.2 % distortion.

So the speakers get at most about 0.5 dB more than a loud song already sends them at
full volume without the tuning. They do get it more often, because everything is loud now.

**What is not covered:** the numbers come from the signal, not from a microphone, and
only the first,
softer version has been judged by ear so far. HP's driver also watches the temperature of
the speakers and this does not. Reports and better values are welcome, please
include your model and board number.

## Test

```sh
python3 test.py
```

Silent, and it does not touch your setup. It runs `install.sh` in a private PipeWire
with dummy outputs, and checks that it finds the speakers and hides the plain ones,
that sound goes through the tuning and gets louder, that nothing clips, that
headphones are left alone, that it never plays on another output when the speakers
are gone, and that off, on and remove work. It needs numpy.

This version passes on the laptop itself with Fedora 44 (WirePlumber 0.5). The first
version also passed in containers with Debian 12, Debian 13, Ubuntu 24.04, Arch Linux
and openSUSE Tumbleweed, where it installed the limiter by itself. Those runs still
have to be repeated. Installing the limiter with `dnf`, `xbps`, `emerge` and `eopkg` is
not tested yet.

## The name

Triton is the Greek sea god whose conch shell was so loud that it scared the giants
away.

## License

Copyright 2026 naveenchander30. [Apache License 2.0](LICENSE): use it, change it and
ship it, also in distributions, as long as you keep the notices.
