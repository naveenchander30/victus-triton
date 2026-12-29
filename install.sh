#!/bin/sh
# victus-triton: louder speakers for HP Victus laptops on Linux.
#
#   ./install.sh            look at this system and set the tuning up
#   ./install.sh -y         the same without questions
#
# Works on any distribution that uses PipeWire, for the current user. The only
# thing that needs root is installing the limiter from your distribution, and
# it asks before it does that. If it guesses wrong, tell it:
#
#   SPEAKER=<node name> LIMITER=<path to the .so> ./install.sh
set -eu

lib=fast_lookahead_limiter_1913.so
config=${XDG_CONFIG_HOME:-$HOME/.config}
conf=$config/pipewire/victus-triton.conf

say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$@" >&2; exit 1; }

ask() {	# without a terminal the answer is no
	[ -z "$yes" ] || return 0
	printf '%s [Y/n] ' "$1"
	{ read -r answer < /dev/tty; } 2> /dev/null || { echo; return 1; }
	case $answer in [Nn]*) return 1 ;; esac
}

# One line per sound card output: priority, name, description.
outputs() {
	pw-cli ls Node 2> /dev/null | awk -F ' = ' '
		function flush() { if (name ~ /^alsa_output/) print prio + 0 "|" name "|" text }
		/^[ \t]*id [0-9]+/ { flush(); name = text = prio = "" }
		{ gsub(/"/, "", $2) }
		$1 ~ /node\.name$/ { name = $2 }
		$1 ~ /node\.description$/ { text = $2 }
		$1 ~ /priority\.session$/ { prio = $2 }
		END { flush() }' | sort -t '|' -k 1,1nr
}

find_speaker() {
	shared=
	speaker=${SPEAKER:-}
	[ -z "$speaker" ] || return 0
	list=$(outputs | grep -viE 'hdmi|displayport|iec958|alsa_output\.usb' || true)
	speaker=$(say "$list" | grep -i speaker | head -n 1 | cut -d '|' -f 2)
	if [ -z "$speaker" ]; then	# one output for the speakers and the headphone jack
		speaker=$(say "$list" | head -n 1 | cut -d '|' -f 2)
		shared=yes
	fi
	[ -n "$speaker" ] || die "No laptop speakers found among these outputs:" \
		"$(outputs | cut -d '|' -f 2,3)" "Choose one with: SPEAKER=<name> ./install.sh"
}

find_limiter() {
	limiter=${LIMITER:-}
	[ -z "$limiter" ] || return 0
	for dir in $(say "${LADSPA_PATH:-}" | tr : ' ') "$HOME/.local/lib/ladspa" "$HOME/.ladspa" \
			/usr/lib64/ladspa /usr/lib/ladspa /usr/lib/*/ladspa /usr/local/lib/ladspa \
			/run/current-system/sw/lib/ladspa "$HOME/.nix-profile/lib/ladspa"; do
		if [ -f "$dir/$lib" ]; then
			limiter=$dir/$lib
			return 0
		fi
	done
	return 1
}

install_limiter() {
	if [ -e /run/ostree-booted ]; then
		die "This system is read-only. Run this, restart, and start the script again:" \
			"  sudo rpm-ostree install ladspa-swh-plugins"
	fi
	case " $distro_like " in
	*fedora*|*rhel*)	cmd="dnf install -y ladspa-swh-plugins" ;;
	*suse*)			cmd="zypper -n install ladspa-swh-plugins" ;;
	*debian*|*ubuntu*)	cmd="apt-get install -y swh-plugins" ;;
	# Named so that pacman does not pick another LADSPA host, such as Ardour.
	*arch*)			cmd="pacman -S --needed --noconfirm pipewire-audio swh-plugins" ;;
	*void*)			cmd="xbps-install -y swh-plugins" ;;
	*gentoo*)		cmd="emerge media-plugins/swh-plugins" ;;
	*solus*)		cmd="eopkg install -y swh-plugins" ;;
	*nixos*)		die "Add ladspaPlugins to your packages, then run this again." ;;
	*)			die "Install Steve Harris' LADSPA plugins (swh-plugins), then run this again." ;;
	esac
	if [ "$(id -u)" != 0 ]; then
		if command -v sudo > /dev/null; then cmd="sudo $cmd"; else cmd="doas $cmd"; fi
	fi
	say "The limiter is missing. This installs it: $cmd"
	ask "Run it now?" || die "Run it yourself, then start this script again."
	$cmd < /dev/null || die "That did not work, see above."
	find_limiter || die "The package is installed, but $lib is not where I looked." \
		"Find it and run: LIMITER=<path> ./install.sh"
}

# Values per board. Give a board its own line once someone has measured it.
choose_values() {
	low=110.0 body=3.0 box=-2.0 voice=2.0 air=4.0 loudness=10.0
	case $board in
	8BB1)	note="measured on this model" ;;	# 15-fa1xxx, such as 15-fa1066TX
	*)	note="values from the 15-fa1066TX, adjust them by ear" ;;
	esac
	case $laptop in
	*[Vv]ictus*) ;;
	*)	note="this is not an HP Victus, so it may not suit the speakers" ;;
	esac
}

write_conf() {
	cat << EOF
# victus-triton: louder speakers for HP Victus laptops on Linux.
# Written by install.sh for $laptop, board $board.
#
# It makes quiet sound much louder and loud songs only slightly louder. HP's
# Windows driver also protects the speakers from heat. This does not, so turn the
# volume down if you hear buzzing.
#
context.properties = {
  log.level = 0
}
context.spa-libs = {
  audio.convert.* = audioconvert/libspa-audioconvert
  support.*       = support/libspa-support
}
context.modules = [
  { name = libpipewire-module-rt args = { } flags = [ ifexists nofail ] }
  { name = libpipewire-module-protocol-native }
  { name = libpipewire-module-client-node }
  { name = libpipewire-module-adapter }
  { name = libpipewire-module-filter-chain
    args = {
      node.description = "Victus speaker tuning"
      media.name = "Victus speaker tuning"
      filter.graph = {
        nodes = [
          # Too low for these speakers. It only costs them headroom.
          { type = builtin name = low_l label = bq_highpass control = { "Freq" = $low "Q" = 0.71 } }
          { type = builtin name = low_r label = bq_highpass control = { "Freq" = $low "Q" = 0.71 } }
          # Raise the gain for more bass, up to about 6.
          { type = builtin name = body_l label = bq_peaking control = { "Freq" = 210.0 "Q" = 0.8 "Gain" = $body } }
          { type = builtin name = body_r label = bq_peaking control = { "Freq" = 210.0 "Q" = 0.8 "Gain" = $body } }
          # Boxiness.
          { type = builtin name = box_l label = bq_peaking control = { "Freq" = 1000.0 "Q" = 1.4 "Gain" = $box } }
          { type = builtin name = box_r label = bq_peaking control = { "Freq" = 1000.0 "Q" = 1.4 "Gain" = $box } }
          # Clearer voices. Lower the gain if they sound sharp.
          { type = builtin name = voice_l label = bq_peaking control = { "Freq" = 2800.0 "Q" = 0.8 "Gain" = $voice } }
          { type = builtin name = voice_r label = bq_peaking control = { "Freq" = 2800.0 "Q" = 0.8 "Gain" = $voice } }
          # Air.
          { type = builtin name = air_l label = bq_highshelf control = { "Freq" = 8000.0 "Q" = 0.71 "Gain" = $air } }
          { type = builtin name = air_r label = bq_highshelf control = { "Freq" = 8000.0 "Q" = 0.71 "Gain" = $air } }
          # Louder, without ever clipping. The input gain sets the loudness: 6 is
          # gentler, 12 is about the most that still helps.
          { type = ladspa name = limiter
            plugin = "$limiter"
            label = fastLookaheadLimiter
            control = {
              "Input gain (dB)" = $loudness
              "Limit (dB)" = -1.0
              "Release time (s)" = 0.15
            } }
        ]
        links = [
          { output = "low_l:Out" input = "body_l:In" }
          { output = "body_l:Out" input = "box_l:In" }
          { output = "box_l:Out" input = "voice_l:In" }
          { output = "voice_l:Out" input = "air_l:In" }
          { output = "air_l:Out" input = "limiter:Input 1" }
          { output = "low_r:Out" input = "body_r:In" }
          { output = "body_r:Out" input = "box_r:In" }
          { output = "box_r:Out" input = "voice_r:In" }
          { output = "voice_r:Out" input = "air_r:In" }
          { output = "air_r:Out" input = "limiter:Input 2" }
        ]
        inputs  = [ "low_l:In" "low_r:In" ]
        outputs = [ "limiter:Output 1" "limiter:Output 2" ]
      }
      audio.rate = 48000
      audio.channels = 2
      audio.position = [ FL FR ]
      capture.props = {
        node.name = "victus-triton"
        media.class = Audio/Sink
        # WirePlumber 0.5 and newer puts it in front of the speakers by itself.
        # With 0.4 it is an output of its own that has to be chosen.
        filter.smart = true
        filter.smart.name = "victus-triton"
        filter.smart.target = { node.name = "$speaker" }
      }
      playback.props = {
        node.name = "victus-triton.output"
        node.passive = true
        target.object = "$speaker"
      }
    }
  }
]
EOF
}

main() {
	yes=
	for arg; do
		case $arg in
		-y|--yes)	yes=yes ;;
		*)		die "usage: install.sh [-y]" ;;
		esac
	done
	[ -z "${SUDO_USER:-}" ] || die "Run this without sudo. It is for your own user."
	# shellcheck disable=SC1091,SC2153
	distro=$( (. /etc/os-release && say "$PRETTY_NAME") 2> /dev/null || uname -s)
	# shellcheck disable=SC1091
	distro_like=$( (. /etc/os-release && say "$ID ${ID_LIKE:-}") 2> /dev/null || true)
	laptop=$(cat /sys/class/dmi/id/product_name 2> /dev/null || say "unknown laptop")
	board=$(cat /sys/class/dmi/id/board_name 2> /dev/null || say "unknown")
	command -v pipewire > /dev/null && command -v pw-cli > /dev/null ||
		die "This needs PipeWire with its command line tools, and $distro does not have them installed."
	pw-cli info 0 > /dev/null 2>&1 || die "PipeWire is installed but not running for this user."

	find_speaker
	choose_values
	say "System:    $distro, PipeWire $(pipewire --version | awk 'END { print $NF }')"
	say "Laptop:    $laptop, board $board"
	say "Speakers:  $speaker"
	say "Tuning:    $note"
	[ -z "$shared" ] || say "Note:      headphones in the laptop's own jack may be changed too."
	find_limiter || install_limiter

	mkdir -p "$(dirname "$conf")"
	write_conf > "$conf.new"
	if [ -f "$conf" ] && ! cmp -s "$conf" "$conf.new"; then
		mv "$conf" "$conf.old"
		say "Your previous version is now $conf.old"
	fi
	mv "$conf.new" "$conf"

	say "Installed: $conf"
	say "  on:   pipewire -c $conf"
}

main "$@"	# at the end, so that a half downloaded script does nothing
