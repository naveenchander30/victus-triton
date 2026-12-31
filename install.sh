#!/bin/sh
# victus-triton: louder speakers for HP Victus laptops on Linux.
# Copyright 2026 naveenchander30. SPDX-License-Identifier: Apache-2.0
#
#   ./install.sh            look at this system, set the tuning up and switch it on
#   ./install.sh -y         the same without asking before it installs a package
#   ./install.sh --off      back to the plain speakers, keeps your settings
#   ./install.sh --on       on again
#   ./install.sh --remove   take everything out again
#   triton low|medium|high  how strong the boost is, once it is installed
#
# Works on any distribution that uses PipeWire, for the current user. The only
# thing that needs root is installing the limiter from your distribution, and
# it asks before it does that. If it guesses wrong, or you want another name in the
# list of outputs, tell it:
#
#   SPEAKER=<node name> LIMITER=<path to the .so> NAME="My speakers" ./install.sh
set -eu

lib=fast_lookahead_limiter_1913.so
config=${XDG_CONFIG_HOME:-$HOME/.config}
hiding=$config/wireplumber/wireplumber.conf.d/victus-triton.conf	# WirePlumber 0.5 and newer
service=$config/pipewire/victus-triton.conf	# everything else
keeper=$config/pipewire/victus-triton.sh
state=${XDG_STATE_HOME:-$HOME/.local/state}/wireplumber/default-nodes
unit=$config/systemd/user/victus-triton.service
autostart=$config/autostart/victus-triton.desktop
switch=$HOME/.local/bin/triton

say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$@" >&2; exit 1; }

ask() {	# without a terminal the answer is no
	[ -z "$yes" ] || return 0
	printf '%s [Y/n] ' "$1"
	{ read -r answer < /dev/tty; } 2> /dev/null || { echo; return 1; }
	case $answer in [Nn]*) return 1 ;; esac
}

has_systemd() { systemctl --user show-environment > /dev/null 2>&1; }

cli() { pw-cli "$@" 2> /dev/null; }	# it complains about objects that come and go

# One line per sound card output: priority, name, description.
outputs() {
	cli ls Node | awk -F ' = ' '
		function flush() { if (name ~ /^alsa_output/) print prio + 0 "|" name "|" text }
		/^[ \t]*id [0-9]+/ { flush(); name = text = prio = "" }
		{ gsub(/"/, "", $2) }
		$1 ~ /node\.name$/ { name = $2 }
		$1 ~ /node\.description$/ { text = $2 }
		$1 ~ /priority\.session$/ { prio = $2 }
		END { flush() }' | sort -t '|' -k 1,1nr
}

node_id() {
	cli ls Node | awk -v name="\"$1\"" '
		/^[ \t]*id [0-9]+/ { id = $2 + 0 }
		$1 == "node.name" && $3 == name { found = id }
		END { print found }'
}

wait_for() {
	for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
		id=$(node_id "$1")
		[ -z "$id" ] || return 0
		sleep 0.3
	done
	return 1
}

volume_of() { wpctl get-volume "$1" 2> /dev/null | awk '{ print $2 }'; }

find_speaker() {
	shared=
	speaker=${SPEAKER:-}
	if [ -z "$speaker" ] && [ -f "$hiding" ]; then	# it is hidden now
		speaker=$(sed -n 's/^# Speakers: //p' "$hiding")
	fi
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

# How strong the boost is, in steps of 2 dB: the gain in front of the last limiter, and
# its limit. The version that crackled in loud movie scenes had the gain of "high", but
# let bass and the loudest moments through at full strength.
level_values() {
	case $1 in
	low)	say 3.0 -5.0 ;;
	medium)	say 5.0 -3.0 ;;
	high)	say 7.0 -1.0 ;;
	esac
}

level_in() {	# the first of these files that has one, or else the default
	for file; do
		[ -f "$file" ] || continue
		for name in low medium high; do
			# shellcheck disable=SC2046
			set -- $(level_values $name)
			if grep -q "\"Input gain (dB)\" = $1 \"Limit (dB)\" = $2 " "$file"; then
				say $name
				return
			fi
		done
	done
	say medium
}

# Values per board. Give a board its own line once someone has measured it.
choose_values() {
	low=150.0 body=4.0 voice=2.0
	level=$(level_in "$hiding" "$hiding.off" "$service")
	# shellcheck disable=SC2046
	set -- $(level_values "$level")
	loudness=$1 ceiling=$2
	flat=0.707 steep=1.0
	# Before 1.4, PipeWire took the Q of low- and highpass filters in decibels.
	case $(pipewire --version | awk 'END { print $NF }') in
	0.*|1.[0-3].*)	flat=0.0 steep=1.25 ;;
	esac
	case $board in
	8BB1)	note="measured on this model" ;;	# 15-fa1xxx, such as 15-fa1066TX
	*)	note="values from the 15-fa1066TX, adjust them by ear" ;;
	esac
	case $laptop in
	*[Vv]ictus*) ;;
	*)	note="this is not an HP Victus, so it may not suit the speakers" ;;
	esac
}

# One side of the equalizer: remove what is too low, shape, split into three bands.
side_nodes() {
	cat << EOF
          { type = builtin name = lowcut1_$1 label = bq_highpass control = { "Freq" = $low "Q" = $flat } }
          { type = builtin name = lowcut2_$1 label = bq_highpass control = { "Freq" = $low "Q" = $steep } }
          { type = builtin name = body_$1 label = bq_peaking control = { "Freq" = 280.0 "Q" = 0.8 "Gain" = $body } }
          { type = builtin name = voice_$1 label = bq_peaking control = { "Freq" = 3000.0 "Q" = 0.8 "Gain" = $voice } }
          { type = builtin name = low1_$1 label = bq_lowpass control = { "Freq" = 600.0 "Q" = $flat } }
          { type = builtin name = low2_$1 label = bq_lowpass control = { "Freq" = 600.0 "Q" = $flat } }
          { type = builtin name = low3_$1 label = bq_allpass control = { "Freq" = 3500.0 "Q" = 0.707 } }
          { type = builtin name = rest1_$1 label = bq_highpass control = { "Freq" = 600.0 "Q" = $flat } }
          { type = builtin name = rest2_$1 label = bq_highpass control = { "Freq" = 600.0 "Q" = $flat } }
          { type = builtin name = mid1_$1 label = bq_lowpass control = { "Freq" = 3500.0 "Q" = $flat } }
          { type = builtin name = mid2_$1 label = bq_lowpass control = { "Freq" = 3500.0 "Q" = $flat } }
          { type = builtin name = high1_$1 label = bq_highpass control = { "Freq" = 3500.0 "Q" = $flat } }
          { type = builtin name = high2_$1 label = bq_highpass control = { "Freq" = 3500.0 "Q" = $flat } }
          { type = builtin name = sum_$1 label = mixer }
EOF
}

side_links() {	# side, limiter channel
	for link in "lowcut1_$1:Out lowcut2_$1:In" "lowcut2_$1:Out body_$1:In" "body_$1:Out voice_$1:In" \
			"voice_$1:Out low1_$1:In" "low1_$1:Out low2_$1:In" "low2_$1:Out low3_$1:In" \
			"voice_$1:Out rest1_$1:In" "rest1_$1:Out rest2_$1:In" \
			"rest2_$1:Out mid1_$1:In" "mid1_$1:Out mid2_$1:In" \
			"rest2_$1:Out high1_$1:In" "high1_$1:Out high2_$1:In" \
			"low3_$1:Out low:Input_$2" "mid2_$1:Out mid:Input_$2" "high2_$1:Out high:Input_$2" \
			"low:Output_$2 sum_$1:In_1" "mid:Output_$2 sum_$1:In_2" "high:Output_$2 sum_$1:In_3" \
			"sum_$1:Out loudness:Input_$2"; do
		to=${link#* }
		say "          { output = \"$(port "${link%% *}")\" input = \"$(port "$to")\" }"
	done
}

port() {	# the ports of the limiter and the mixer have a space in their names
	case $1 in *put_[12]|*:In_[123]) say "${1%_*} ${1##*_}" ;; *) say "$1" ;; esac
}

limiter_node() {	# name, gain, limit, release
	cat << EOF
          { type = ladspa name = $1 plugin = "$limiter" label = fastLookaheadLimiter
            control = { "Input gain (dB)" = $2 "Limit (dB)" = $3 "Release time (s)" = $4 } }
EOF
}

# The tuning itself, the same for both ways to load it.
filter() {
	cat << EOF
      node.description = "$title"
      media.name = "$title"
      filter.graph = {
        nodes = [
          # Left and right. "lowcut" removes bass that these speakers cannot play and
          # that only costs loudness. Raise the gain of "body" if it sounds thin, and
          # lower the gain of "voice" if it sounds sharp. The rest splits the sound at
          # 600 and 3500 Hz, so that a drum does not turn the voices down.
$(side_nodes l)
$(side_nodes r)
          # Each band gets louder and is held back by itself. The limit of "low" is the
          # lowest: strong bass is what makes small speakers crackle in loud scenes.
$(limiter_node low 15.0 -14.0 0.15)
$(limiter_node mid 18.0 -4.0 0.12)
$(limiter_node high 18.0 -8.0 0.08)
          # All together, without ever clipping. The command "triton" sets these two: the
          # gain is how loud everything gets, the limit is for the loudest moments.
$(limiter_node loudness "$loudness" "$ceiling" 0.1)
        ]
        links = [
$(side_links l 1)
$(side_links r 2)
        ]
        inputs  = [ "lowcut1_l:In" "lowcut1_r:In" ]
        outputs = [ "loudness:Output 1" "loudness:Output 2" ]
      }
      audio.rate = 48000
      audio.channels = 2
      audio.position = [ FL FR ]
      capture.props = {
        node.name = "victus-triton"
        media.class = Audio/Sink
$1
      }
      playback.props = {
        node.name = "victus-triton.output"
        node.passive = true
        # Never play on another output, not even when the speakers are gone.
$2
        target.object = "$speaker"
      }
EOF
}

header() {
	cat << EOF
# victus-triton: louder speakers for HP Victus laptops on Linux.
# Written by install.sh for $laptop, board $board.
# Speakers: $speaker
#
# It makes quiet sound much louder and loud songs only slightly louder. HP's
# Windows driver also protects the speakers from heat. This does not, so turn the
# volume down if you hear buzzing.
#
EOF
}

# The command that picks how strong the boost is. It changes the tuning while it runs, so
# the sound goes on, and the configuration, so that it stays.
write_switch() {
	if [ -e "$switch" ] && ! grep -q victus-triton "$switch"; then
		say "There is another program called $switch, so the command that changes the" \
			"boost is left out."
		return 0
	fi
	mkdir -p "$(dirname "$switch")"
	cat > "$switch" << EOF
#!/bin/sh
# triton: how strong victus-triton boosts the speakers. Written by its install.sh.
set -eu
conf="$hiding"
[ -f "\$conf" ] || conf="$service"
[ -f "\$conf" ] || { echo "The tuning is switched off." >&2; exit 1; }

values() {	# gain and limit
	case \$1 in
	low)	echo $(level_values low) ;;
	medium)	echo $(level_values medium) ;;
	high)	echo $(level_values high) ;;
	esac
}

setting() {	# as it is in the configuration
	v=\$(values "\$1")
	echo "\"Input gain (dB)\" = \${v% *} \"Limit (dB)\" = \${v#* } "
}

case \${1:-} in
low|medium|high)
	new=\$(mktemp)
	sed "/name = loudness /{n;s/\"Input.*\"Release/\$(setting "\$1")\"Release/;}" "\$conf" > "\$new"
	cat "\$new" > "\$conf"	# it may be a link, which has to stay one
	rm "\$new"
	id=\$(pw-cli ls Node 2> /dev/null | awk '/^[ \t]*id [0-9]+/ { id = \$2 + 0 }
		\$1 == "node.name" && \$3 == "\"victus-triton\"" { print id }')
	v=\$(values "\$1")
	[ -z "\$id" ] || pw-cli set-param "\$id" Props "{ params = [
		\"loudness:Input gain (dB)\" \${v% *} \"loudness:Limit (dB)\" \${v#* } ] }" > /dev/null 2>&1
	echo "The boost is \$1 now." ;;
'')
	for level in low medium high; do
		mark=' '
		if grep -q "\$(setting \$level)" "\$conf"; then mark='*'; fi
		echo "\$mark \$level"
	done
	echo "Change it with: triton low, triton medium or triton high" ;;
*)
	echo "usage: triton [low | medium | high]" >&2
	exit 2 ;;
esac
EOF
	chmod +x "$switch"
}

wait_for_speakers='        node.dont-fallback = true
        node.linger = true'

# WirePlumber 0.5 and newer can put the tuning in the place of the speakers: it
# exists while they do, and applications no longer see the plain ones.
write_hiding() {
	header
	cat << EOF
# After an edit: systemctl --user restart wireplumber
wireplumber.profiles = {
  main = {
    node.software-dsp = required
    pw.node-factory.adapter = required
  }
}
node.software-dsp.rules = [
  { matches = [ { node.name = "$speaker" } ]
    actions = { create-filter = { hide-parent = true filter-graph = {
$(filter "        priority.session = $((priority + 1))" "$wait_for_speakers")
    } } } }
]
EOF
}

# With an older one it runs as a service of its own, next to the plain speakers.
write_service() {
	never_move=$wait_for_speakers
	[ -z "$old_wireplumber" ] || never_move='        node.dont-reconnect = true'	# all it knows
	header
	cat << EOF
# After an edit: systemctl --user restart victus-triton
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
$(filter "        # Newer versions of WirePlumber put it in front of the speakers by themselves.
        filter.smart = true
        filter.smart.name = \"victus-triton\"
        filter.smart.target = { node.name = \"$speaker\" }" "$never_move")
    }
  }
]
EOF
}

# Headphones must never get what is made for the speakers, so the service only runs
# the tuning while the speakers are there. Then headphones take over by themselves.
write_keeper() {
	cat > "$keeper" << EOF
#!/bin/sh
# victus-triton: runs the tuning while the speakers are there. Written by install.sh.
tuning=
stop() { [ -z "\$tuning" ] || { kill "\$tuning"; wait "\$tuning"; } 2> /dev/null; tuning=; }
trap stop EXIT
trap 'exit 0' TERM INT HUP
while nodes=\$(pw-cli ls Node 2> /dev/null) && [ -n "\$nodes" ]; do
	case \$nodes in
	*'"$speaker"'*)
		case \$nodes in *'"victus-triton"'*) ;; *)
			stop
			pipewire -c "$service" &
			tuning=\$!
		esac ;;
	*)	stop ;;
	esac
	sleep 2 &
	wait \$!
done
EOF
}

write_unit() {
	mkdir -p "$(dirname "$unit")"
	cat > "$unit" << EOF
[Unit]
Description=Louder speakers for HP Victus laptops
After=pipewire.service wireplumber.service
BindsTo=pipewire.service

[Service]
ExecStart=/bin/sh "$keeper"
Restart=on-failure
Slice=session.slice

[Install]
WantedBy=pipewire.service
EOF
	systemctl --user daemon-reload
}

write_autostart() {	# for systems without systemd
	mkdir -p "$(dirname "$autostart")"
	cat > "$autostart" << EOF
[Desktop Entry]
Type=Application
Name=victus-triton
Comment=Louder speakers for HP Victus laptops
Exec=sh "$keeper"
NoDisplay=true
EOF
}

stop_service() {
	if has_systemd; then
		systemctl --user disable --now --quiet victus-triton 2> /dev/null || true
	fi
	pkill -f "sh $keeper" 2> /dev/null || true
	pkill -f "pipewire -c $service" 2> /dev/null || true
	rm -f "$autostart"
}

start_service() {
	speaker=$(sed -n 's/^# Speakers: //p' "$service")
	write_keeper
	if has_systemd; then
		write_unit
		systemctl --user enable --quiet victus-triton
		systemctl --user restart victus-triton
	else
		write_autostart
		pkill -f "sh $keeper" 2> /dev/null || true
		pkill -f "pipewire -c $service" 2> /dev/null || true
		nohup sh "$keeper" > /dev/null 2>&1 &
	fi
	wait_for victus-triton || die "It did not start. To see why: pipewire -c $service"
	# Older WirePlumber does not insert it by itself, so make it the output.
	[ -z "$old_wireplumber" ] || wpctl set-default "$id"
}

# Restart WirePlumber, and in between replace one output by another in the list of
# outputs you chose before. Headphones that came first in it still come first.
restart_wireplumber() {	# old name, new name
	if has_systemd && systemctl --user is-active --quiet wireplumber; then
		systemctl --user stop wireplumber
	else	# only the one that belongs to this PipeWire
		pid=$(cli ls Client | awk -F '"' '/pipewire\.sec\.pid/ { pid = $2 }
			/application\.name = "WirePlumber"/ { print pid; exit }')
		[ -z "$pid" ] || kill "$pid"
		sleep 1
	fi
	if [ -f "$state" ]; then
		awk -F = -v old="$1" -v new="$2" '$2 == old { print $1 "=" new; next } { print }' \
			"$state" > "$state.new" && mv "$state.new" "$state"
	fi
	if has_systemd; then
		systemctl --user start wireplumber
	else
		nohup wireplumber > /dev/null 2>&1 &
	fi
}

# The volume of the hidden speakers can only be reached through the sound card.
card_volume() {	# 0 to 1
	card=alsa_card.${speaker#alsa_output.}
	card=${card%.*}
	id=$(cli ls Device | awk -v name="\"$card\"" '/^[ \t]*id [0-9]+/ { id = $2 + 0 }
		$1 == "device.name" && $3 == name { print id }')
	[ -n "$id" ] || return 0
	route=$(cli enum-params "$id" Route | awk '
		/^ *Object:.*Param:Route/ { index_ = device = speaker = "" }
		want { if (want == "index") index_ = $2; else device = $2; want = "" }
		/^    Prop:.*Route:index \(/ { want = "index" }
		/^    Prop:.*Route:device \(/ { want = "device" }
		/"port\.type"/ { getline; if (/speaker/) speaker = 1 }
		speaker && index_ != "" && device != "" { print "index: " index_ ", device: " device; exit }')
	[ -n "$route" ] || return 0
	cli set-param "$id" Route "$(awk -v v="$1" -v r="$route" 'BEGIN { v = v ^ 3
		printf "{ %s, props: { mute: false, channelVolumes: [ %f, %f ] }, save: true }", r, v, v }')" > /dev/null
}

keep_volume() {	# put the volume and mute of before on this output
	wpctl set-volume "$1" "${volume:-0.5}"
	wpctl set-mute "$1" "$muted"
}

read_volume() {	# from the first of these outputs that is there
	volume='' muted=0
	for name; do
		id=$(node_id "$name")
		[ -n "$id" ] || continue
		volume=$(volume_of "$id")
		case $(wpctl get-volume "$id") in *MUTED*) muted=1 ;; esac
		return 0
	done
}

start_hiding() {
	read_volume victus-triton "$speaker"
	restart_wireplumber "$speaker" victus-triton
	if ! wait_for victus-triton; then
		mv "$hiding" "$hiding.off"
		restart_wireplumber victus-triton "$speaker"
		die "It did not start, so the plain speakers are back. To see why:" \
			"  journalctl --user -b -u wireplumber"
	fi
	sleep 0.5
	keep_volume "$id"
	card_volume 1	# from here on the volume belongs in front of the tuning
}

stop_hiding() {
	read_volume victus-triton
	[ -z "$volume" ] || card_volume "$volume"
	sleep 1.5	# WirePlumber saves the volume after a moment
	mv "$hiding" "$hiding.off"
	restart_wireplumber victus-triton "$speaker"
	if wait_for "$speaker" && [ -n "$volume" ]; then
		sleep 0.5
		keep_volume "$id"
	fi
}

switch_off() {
	if [ -f "$hiding" ]; then stop_hiding; else stop_service; fi
}

switch_on() {
	if [ -f "$hiding.off" ]; then
		mv "$hiding.off" "$hiding"
		start_hiding
	elif [ -f "$service" ]; then
		start_service
	elif [ ! -f "$hiding" ]; then
		die "It is not installed yet. Run this without --on."
	fi
}

main() {
	yes='' action=install
	for arg; do
		case $arg in
		-y|--yes)	yes=yes ;;
		--on|--off|--remove)	action=${arg#--} ;;
		*)		die "usage: install.sh [-y] [--on | --off | --remove]" ;;
		esac
	done
	[ -z "${SUDO_USER:-}" ] || die "Run this without sudo. It is for your own user."
	command -v pipewire > /dev/null && command -v pw-cli > /dev/null ||
		die "This needs PipeWire with its command line tools, and they are not installed."
	cli info 0 > /dev/null || die "PipeWire is installed but not running for this user."
	old_wireplumber=$(wireplumber --version 2> /dev/null | grep -o ' 0\.[1-4]\.[0-9]*' | head -n 1 || true)
	case $action in
	on)	speaker=$(sed -n 's/^# Speakers: //p' "$hiding.off" 2> /dev/null || true)
		switch_on
		say "It is on, and stays on after a restart."
		return ;;
	off|remove)
		speaker=$(sed -n 's/^# Speakers: //p' "$hiding" 2> /dev/null || true)
		switch_off
		say "It is off, and stays off after a restart."
		[ $action = remove ] || return 0
		rm -f "$hiding" "$hiding.off" "$hiding.old" "$service" "$service.old" "$keeper" "$unit"
		if grep -qs victus-triton "$switch"; then rm "$switch"; fi
		if has_systemd; then systemctl --user daemon-reload; fi
		say "Removed. The limiter package is still installed."
		return ;;
	esac

	# shellcheck disable=SC1091,SC2153
	distro=$( (. /etc/os-release && say "$PRETTY_NAME") 2> /dev/null || uname -s)
	# shellcheck disable=SC1091
	distro_like=$( (. /etc/os-release && say "$ID ${ID_LIKE:-}") 2> /dev/null || true)
	laptop=$(cat /sys/class/dmi/id/product_name 2> /dev/null || say "unknown laptop")
	board=$(cat /sys/class/dmi/id/board_name 2> /dev/null || say "unknown")
	find_speaker
	choose_values
	say "System:    $distro, PipeWire $(pipewire --version | awk 'END { print $NF }')"
	say "Laptop:    $laptop, board $board"
	say "Speakers:  $speaker"
	say "Tuning:    $note"
	[ -z "$shared" ] || say "Note:      headphones in the laptop's own jack may be changed too."
	find_limiter || install_limiter

	title=$(say "${NAME:-Triton Speakers}" | tr -d '"\\')
	conf=$hiding write=write_hiding
	# The jack of some laptops is on the same output. Hiding that one would leave the
	# headphones without a volume of their own.
	if [ -n "$old_wireplumber" ] || [ -n "$shared" ]; then conf=$service write=write_service; fi
	priority=$(outputs | awk -F '|' -v name="$speaker" '$2 == name { print $1 }')
	if [ -z "$priority" ] && [ -f "$hiding" ]; then
		priority=$(($(sed -n 's/.*priority\.session = //p' "$hiding") - 1))
	fi
	priority=${priority:-1000}
	mkdir -p "$(dirname "$conf")"
	$write > "$conf.new"
	if [ -f "$conf" ] && ! cmp -s "$conf" "$conf.new"; then
		cp "$conf" "$conf.old"
		say "Your previous version is now $conf.old"
	fi
	mv "$conf.new" "$conf"
	say "Installed: $conf"

	if [ "$conf" = "$hiding" ]; then
		stop_service	# from an earlier version of this script
		rm -f "$service" "$service.old" "$keeper" "$unit" "$hiding.off"
		start_hiding
		say "It is on, and stays on after a restart. The output is called \"$title\"" \
			"and takes the place of the plain speakers in the list."
	else
		start_service
		say "It is on, and stays on after a restart."
		[ -z "$old_wireplumber" ] ||
			say "The output is called \"$title\". Keep the plain speakers at full volume."
	fi
	write_switch
	case :$PATH: in *:"${switch%/*}":*) command=triton ;; *) command=$switch ;; esac
	say "The boost is $level. To change it: $command low, $command medium or $command high"
	say "To switch it off or on, or to remove it, run this script with --off, --on or --remove."
}

main "$@"	# at the end, so that a half downloaded script does nothing
