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
| Speech gets | about 9 dB louder |
| Music at streaming level gets | about 6 dB louder |
| Already loud songs get | 2 to 3 dB louder |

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
| WirePlumber version | puts the tuning in front of the speakers, or makes it an output of its own on older versions |
| systemd or not | adds a user service, or a login entry |

Run it as your normal user, without sudo. Start at medium volume, and turn it down
if you hear buzzing.

```sh
systemctl --user disable --now victus-triton    # off
systemctl --user enable --now victus-triton     # on
curl -fsSL https://raw.githubusercontent.com/naveenchander30/victus-triton/main/install.sh | sh -s -- --remove
```

- **Ubuntu 24.04, Debian 12 and their relatives** have an older WirePlumber (0.4).
  There the tuning shows up as an output called "Victus speaker tuning". Choose it
  for the speakers, and your headphones as usual.
- **NixOS and read-only systems** such as Silverblue and Bazzite can't install the
  limiter on the fly. The script tells you what to add.
- **Alpine** does not package the limiter. If you build swh-plugins yourself, run
  `LIMITER=<path to fast_lookahead_limiter_1913.so> ./install.sh`.
- **If it picks the wrong output**, list them with `pw-cli ls Node | grep alsa_output`
  and run `SPEAKER=<name> ./install.sh`.
- **PulseAudio without PipeWire** is not supported.

## Adjust it

Edit `~/.config/pipewire/victus-triton.conf`, then run
`systemctl --user restart victus-triton`.

| If it sounds | Change |
|---|---|
| Still too quiet | `Input gain (dB)` up to 12 |
| Squashed or tiring | `Input gain (dB)` down to 6 |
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
apps -> remove deep bass -> equalizer -> +10 dB -> limiter at -1 dB -> speakers
```

1. **Remove what the speakers cannot play.** Bass below 110 Hz is inaudible on
   them but uses up most of the room for loudness.
2. **Shape the rest.** A little more body at 210 Hz, clearer voices at 2.8 kHz, more
   air above 8 kHz, slightly less at 1 kHz.
3. **Turn it up by 10 dB**, and let a limiter that looks ahead catch the peaks, so
   it never clips.

Quiet sound gets the full 10 dB. Loud songs are already close to the most the chip
can put out, so they gain less.

## How it was made

1. **Look for a fault first.** I checked the mixer, the chip's registers, the kernel
   source, the log and HP's Windows driver for anything that limits the volume or
   leaves a speaker off. There was none, which left processing.
2. **Try candidates on the same recordings.** I ran speech, a song at streaming level
   (-14 LUFS) and a loud song (-9.5 LUFS) through each one, and measured the loudness
   (EBU R128) after a filter that imitates small speakers with nothing below 250 Hz.
3. **Watch the power as well.** Louder must not mean overheated, so I compared the
   strongest second of each recording with what plain Linux already sends.
4. **Keep the simplest one that works.** Adding a compressor made music gain less than
   the limiter alone, so there is none.

| Recording | Heard | Strongest second, before and after |
|---|---|---|
| Speech | +9.5 dB | -19.8 to -10.9 dB |
| Song at streaming level | +5.9 dB | -14.9 to -10.1 dB |
| Loud song | +2.6 dB | -10.3 to -9.4 dB |

So the speakers get at most about 1 dB more than a loud song already sends them at
full volume without the tuning.

**What is not covered:** the numbers come from the signal, not from a microphone, and
nobody has judged the result by ear yet. HP's driver also watches the temperature of
the speakers and this does not. Reports and better values are welcome, please
include your model and board number.

## Test

```sh
python3 test.py
```

Silent, and it does not touch your setup. It runs `install.sh` in a private PipeWire
with dummy outputs, and checks that it finds the speakers, that sound goes through
the tuning, that quiet sound gets louder, that nothing clips and that headphones are
left alone. It needs numpy.

It passes on the laptop itself with Fedora 44, and in containers with Debian 12,
Debian 13, Ubuntu 24.04, Arch Linux and openSUSE Tumbleweed, where it also installed
the limiter by itself. Installing the limiter is not tested yet with `dnf`, `xbps`,
`emerge` and `eopkg`.

## The name

Triton is the Greek sea god whose conch shell was so loud that it scared the giants
away.
