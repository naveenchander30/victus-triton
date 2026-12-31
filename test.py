#!/usr/bin/env python3
# Copyright 2026 naveenchander30. SPDX-License-Identifier: Apache-2.0
"""Runs install.sh in a private PipeWire and measures what it does.

    python3 test.py        installs no packages
    python3 test.py -y     lets install.sh install the limiter, for use in a container

Silent: that PipeWire has no sound card and no network outputs. The speakers are a
dummy output with a realistic name, and the recording is taken from what arrives there. Nothing in
your own configuration is touched. Needs PipeWire, WirePlumber and numpy.
"""
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RATE = 48000
SPEAKER = os.environ.get("SPEAKER", "alsa_output.pci-0000_00_1f.3.HiFi__Speaker__sink")
HDMI = "alsa_output.pci-0000_00_1f.3.HiFi__HDMI1__sink"
DUMMY = """{ factory = adapter args = { factory.name = support.null-audio-sink
  node.name = "%s" node.description = "Dummy" media.class = Audio/Sink audio.position = [ FL FR ]
  priority.session = 1000 audio.rate = 48000 monitor.passthrough = true object.linger = true } }"""
MIC = "alsa_input.pci-0000_00_1f.3.HiFi__Mic1__source"
DUMMY_MIC = DUMMY.replace("Audio/Sink", "Audio/Source/Virtual").replace("= 1000 ", "= 2000 ") % MIC
NO_HARDWARE = {
    "wireplumber.conf.d/test.conf": """wireplumber.profiles = { main = {
  monitor.alsa = disabled, monitor.alsa-midi = disabled, monitor.bluez = disabled
  monitor.bluez-midi = disabled, monitor.v4l2 = disabled, monitor.libcamera = disabled
  hardware.audio = disabled, hardware.bluetooth = disabled
  hardware.video-capture = disabled } }""",
    # WirePlumber 0.4
    "main.lua.d/90-test.lua": "alsa_monitor.enabled = false\nv4l2_monitor.enabled = false\n",
    "bluetooth.lua.d/90-test.lua": "bluez_monitor.enabled = false\n",
}


# The gain for sound that is too quiet for the limiters, the same on every version.
EXPECTED = {150: 18.6, 300: 24.8, 600: 23.2, 1000: 23.5, 2000: 24.4, 3500: 24.8, 6000: 23.6,
            12000: 23.0}


class Rig:
    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="triton-")
        self.procs = []
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("PIPEWIRE", "PULSE", "DBUS_SESSION"))}
        # The installer looks here for the limiter, whatever HOME is below.
        self.env.setdefault("LADSPA_PATH", os.path.expanduser("~/.local/lib/ladspa"))
        self.env |= {"XDG_RUNTIME_DIR": self.dir, "XDG_CONFIG_HOME": self.dir + "/conf",
                     "XDG_STATE_HOME": self.dir + "/state", "HOME": self.dir}
        self.env.pop("SPEAKER", None)
        # Only this configuration, without the network outputs a system may have set up.
        self.write("../daemon/pipewire.conf", system_config("pipewire.conf"))
        self.write("../daemon/pipewire.conf.d/outputs.conf", "context.objects = [ %s ]" % " ".join(
            [DUMMY % name for name in (HDMI, SPEAKER, "headphones")] + [DUMMY_MIC]))
        # Programs of this test that may see the speakers while they are hidden.
        self.write("../insider/client.conf", system_config("client.conf"))
        self.write("../insider/client.conf.d/insider.conf",
                   "context.properties = { wireplumber.daemon = true }")
        self.insider = {"PIPEWIRE_CONFIG_DIR": self.dir + "/insider"}
        for name, text in NO_HARDWARE.items():
            self.write("wireplumber/" + name, text)
        self.spawn("pipewire", PIPEWIRE_CONFIG_DIR=self.dir + "/daemon")
        self.wait(lambda: SPEAKER in self.run("pw-cli", "ls", "Node"), "PipeWire")
        version = re.search(r"libwireplumber (\d+)\.(\d+)", self.run("wireplumber", "--version"))
        self.automatic = not version or tuple(map(int, version.groups())) >= (0, 5)
        # The old one quits without a session bus, so it gets a private one.
        self.spawn(*([] if self.automatic else ["dbus-run-session", "--"]), "wireplumber")
        time.sleep(1.5)

    def write(self, name, text):
        path = os.path.normpath(os.path.join(self.dir, "conf", name))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def spawn(self, *cmd, **env):
        with open(os.path.join(self.dir, "log"), "ab") as log:
            p = subprocess.Popen(cmd, env=self.env | env, stdout=log, stderr=log)
        self.procs.append(p)
        return p

    def run(self, *cmd):
        return subprocess.run(cmd, env=self.env | self.insider, capture_output=True, text=True,
                              timeout=60).stdout

    def outputs(self):
        """The outputs an ordinary program sees, and the default one. Also checks the microphone."""
        def ask(*cmd):
            return subprocess.run(cmd, env=self.env, capture_output=True, text=True, timeout=20).stdout
        names = re.findall(r'node\.name = "([^"]+)"', ask("pw-cli", "ls", "Node"))
        def default(kind):
            found = re.search(r'"name":\s*"([^"]+)"', ask("pw-metadata", "0", "default.audio." + kind))
            return found and found.group(1)
        # WirePlumber needs a moment after it starts, until it has seen everything.
        self.wait(lambda: default("sink") and default("source") == MIC, "the microphone as default")
        return names, default("sink")

    @staticmethod
    def wait(condition, what, timeout=40):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if condition():
                return
            time.sleep(0.1)
        raise AssertionError(f"timed out waiting for {what}")

    def install(self, *options):
        # A session of its own, so that it cannot ask questions on this terminal.
        r = subprocess.run([os.path.join(HERE, "install.sh"), *options], env=self.env, text=True,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, start_new_session=True, timeout=300)
        print("     | " + r.stdout.strip().replace("\n", "\n     | ").replace(self.dir, "~"))
        assert r.returncode == 0, "install.sh failed"
        return r.stdout

    def through(self, target, arrives_at, sound):
        """Play to one output and return what arrives at another, and the links."""
        path, out = self.dir + "/in.wav", self.dir + "/out.wav"
        write_wav(path, sound)
        rec = self.spawn("pw-record", "--target", "0", "--format", "s16", "--rate", str(RATE),
                         "--channels", "2", out, PIPEWIRE_PROPS="{ node.name = rec }", **self.insider)
        self.wait(lambda: "rec:input_FR" in self.run("pw-link", "-i"), "the recorder")
        for c in "LR":
            self.run("pw-link", f"{arrives_at}:monitor_F{c}", f"rec:input_F{c}")
        play = self.spawn("pw-play", *(["--target", target] if target else []), path)
        time.sleep(1.5)
        links = self.run("pw-link", "-l")
        play.wait(60)
        time.sleep(0.3)
        rec.send_signal(signal.SIGINT)
        rec.wait(10)
        with open(out, "rb") as f:
            data = f.read()
        data = data[data.index(b"data") + 8:]
        y = np.frombuffer(data[:len(data) // 4 * 4], "<i2").reshape(-1, 2) / 32768
        heard = np.nonzero(np.abs(y[:, 0]) > 1e-3)[0]
        assert len(heard) and np.ptp(heard) > RATE, "nothing arrived"
        return y[heard[0] + RATE // 10:heard[-1] - RATE // 10], links

    def close(self):
        for p in reversed(self.procs):
            p.terminate()
        for p in self.procs:
            p.wait(10)
        shutil.rmtree(self.dir)


def system_config(name):
    for folder in "/etc/pipewire", "/usr/share/pipewire":
        if os.path.exists(f"{folder}/{name}"):
            with open(f"{folder}/{name}") as f:
                return f.read()
    sys.exit(f"{name} not found")


def write_wav(path, x):
    data = (np.clip(x, -1, 1) * 32767).astype("<i2").tobytes()
    with open(path, "wb") as f:
        f.write(b"RIFF" + np.uint32(36 + len(data)).tobytes() + b"WAVEfmt " +
                np.array([16, 0x20001, RATE, RATE * 4, 0x100004], "<u4").tobytes() +
                b"data" + np.uint32(len(data)).tobytes() + data)


def spectrum(x):
    window = np.hanning(8192)
    return np.mean([np.abs(np.fft.rfft(x[i:i + 8192, 0] * window)) ** 2
                    for i in range(0, len(x) - 8192, 4096)], axis=0)


def check(rig):
    text = rig.install(*sys.argv[1:])
    assert re.search(rf"Speakers: +{re.escape(SPEAKER)}\n", text), "wrong speakers"
    print("ok   the installer finds the speakers and the limiter, and switches the tuning on")

    names, default = rig.outputs()
    assert default == "victus-triton", f"the default output is {default}"
    if rig.automatic:
        assert SPEAKER not in names and "headphones" in names, names
        print("ok   the tuning takes the place of the plain speakers in the list of outputs")
    # The sound card can go away for a moment, for example after sleep. This comes
    # before any sound: WirePlumber 0.4.13 crashes when a used output is removed, with or
    # without the tuning.
    speaker = re.search(rf'id (\d+),(?:(?!\tid ).)*?"{re.escape(SPEAKER)}"',
                        rig.run("pw-cli", "ls", "Node"), re.S).group(1)
    rig.run("pw-cli", "destroy", speaker)
    end = time.monotonic() + 5
    while time.monotonic() < end:
        fed = re.findall(r"^\s*\|-> (?!victus-triton)(\S+):playback", rig.run("pw-link", "-l"), re.M)
        assert not fed, f"without the speakers it plays on {fed[0]}"
    rig.wait(lambda: "victus-triton" not in rig.outputs()[0], "the tuning to leave the list of outputs")
    rig.run("pw-cli", "create-node", "adapter", DUMMY[DUMMY.index("args = ") + 7:-2] % SPEAKER)
    rig.wait(lambda: re.search(rf"\|-> {re.escape(SPEAKER)}:playback_FL", rig.run("pw-link", "-l")),
             "the tuning to come back")
    print("ok   it makes room for other outputs while the speakers are gone, and comes back")

    target = "victus-triton"
    noise = np.random.default_rng(1).uniform(-1, 1, (RATE * 3, 2))

    x = noise * 0.03
    y, links = rig.through(target, SPEAKER, x)
    assert "victus-triton:playback_FL" in links, links
    assert re.search(rf"{re.escape(SPEAKER)}:playback_FL\n\s*\|<- victus-triton.output", links), links
    print("ok   sound for the speakers goes through the tuning" +
          ("" if rig.automatic else " (next to the plain ones: WirePlumber 0.4)"))

    y, _ = rig.through(target, SPEAKER, x / 10)  # too quiet for the limiters
    gain = 10 * np.log10(spectrum(y) / spectrum(x / 10))
    freq = np.fft.rfftfreq(8192, 1 / RATE)
    at = {f: float(np.mean(gain[(freq > f * 0.93) & (freq < f * 1.07)])) for f in EXPECTED}
    print("     gain: " + ", ".join(f"{f} Hz {g:+.1f} dB" for f, g in at.items()))
    assert all(abs(at[f] - g) < 1 for f, g in EXPECTED.items()), f"expected {EXPECTED}"
    assert np.mean(gain[(freq > 20) & (freq < 60)]) < 0, "bass the speakers cannot play is not removed"
    print("ok   quiet sound gets about 23 dB louder, with the tone it should have")

    y, _ = rig.through(target, SPEAKER, noise)
    peak, power = np.abs(y).max(), np.sqrt((y ** 2).mean() / (noise ** 2).mean())
    assert peak < 0.72, f"peak {peak:.3f}"
    assert power < 1, f"full scale sound gets {power:.2f} times stronger"
    print(f"ok   full scale sound does not clip (peak {peak:.2f}) or get stronger")

    triton = rig.dir + "/.local/bin/triton"
    was = np.mean(gain[(freq > 300) & (freq < 6000)])
    for level, step, top in ("low", -2, 0.57), ("high", 2, 0.9):
        rig.run(triton, level)
        assert f"* {level}\n" in rig.run(triton), f"it does not say that the boost is {level}"
        y, _ = rig.through(target, SPEAKER, x / 10)
        now = np.mean((10 * np.log10(spectrum(y) / spectrum(x / 10)))[(freq > 300) & (freq < 6000)])
        assert abs(now - was - step) < 0.5, f"{level} changes the sound by {now - was:.1f} dB"
        y, _ = rig.through(target, SPEAKER, noise)
        assert np.abs(y).max() < top, f"{level} has a peak of {np.abs(y).max():.2f}"
        print(f"ok   the boost can be set to {level} while it runs ({now - was:+.1f} dB)")
    assert "The boost is high" in rig.install(), "a new installation forgets the boost"
    y, _ = rig.through(target, SPEAKER, x / 10)
    now = np.mean((10 * np.log10(spectrum(y) / spectrum(x / 10)))[(freq > 300) & (freq < 6000)])
    assert abs(now - was - 2) < 0.5, f"after a restart it is {now - was:.1f} dB"
    print("ok   the boost stays after a restart and a new installation")

    y, _ = rig.through("headphones", "headphones", x)
    assert abs(20 * np.log10(y.std() / x.std())) < 0.1, "headphones are changed"
    print("ok   headphones are left alone")

    rig.install("--off")
    names, default = rig.outputs()
    assert SPEAKER in names and "victus-triton" not in names and default != "victus-triton", names
    y, _ = rig.through(SPEAKER, SPEAKER, x)
    assert abs(20 * np.log10(y.std() / x.std())) < 0.1, "the speakers are still changed"
    rig.install("--on")
    names, default = rig.outputs()
    assert (SPEAKER not in names or not rig.automatic) and default == "victus-triton", names
    print("ok   it can be switched off and on")

    rig.install("--remove")
    left = [f for d in ("/conf", "/.local") for _, _, files in os.walk(rig.dir + d) for f in files
            if "triton" in f]
    assert SPEAKER in rig.outputs()[0] and not left, left
    print("ok   it can be removed")
    print("ok   the microphone stayed the default all the time")


def main():
    rig = Rig()
    try:
        check(rig)
    except AssertionError as e:
        with open(rig.dir + "/log", errors="replace") as f:
            sys.exit(f"FAIL {e}\n" + "".join(f.readlines()[-15:]))
    finally:
        rig.close()


if __name__ == "__main__":
    main()
