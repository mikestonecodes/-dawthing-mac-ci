#!/bin/sh
# Every bundled CLAP plugin loaded and heard through `dawthing render`: each
# instrument playing two notes, each effect on a kick. A plugin that is not
# found, will not load or stays silent fails it. Run with the dawthing
# binary; the plugins are wherever that binary's clap_scan looks.
#
# With FILTER, the plugins `dawthing plugins` lists in VST3, VST2 and AU
# whose line matches it are checked too, each as its kind.
#
#   tools/ci/plugin_check.sh DAWTHING OUTDIR [FILTER]
bin=$1 out=$2 filter=${3:-}
mkdir -p "$out"
fail=0
INSTRUMENTS="org.surge-synth-team.surge-xt com.digital-suburban.dexed org.surge-synth-team.OB-Xf org.baconpaul.six-sines com.thewavewarden.odin2 org.surge-synth-team.monique-monosynth co.midilab.JC303"
EFFECTS="org.surge-synth-team.surge-xt-fx org.chowdsp.CHOWTapeModel com.airwindows.consolidated ch.toguaudioline.talreverb4 michaelwillis.dragonfly.hall michaelwillis.dragonfly.plate michaelwillis.dragonfly.room michaelwillis.dragonfly.early"
inst() {
	cat <<P
dawthing 1 bpm 128.000 chan 9 sound 9
chan 0 3 0 0 0 0.000 0.000 0 0 0.000 0 Master
chan 8 1 0 0 8 0.000 0.000 0 0 0.000 0 Synth
inst 8 2 0 0 0 0 0 0 0 0 $1 - -
lane 118 8
sound 8 2 0 0 0.0000 4.0000 0.0000 0.0000 100.0000 0.0000 0.0000 0.0000 0.0000 0.0000 0.0000 0.0000 0.0000 0.0000 Synth
note 8 0.00000 1.00000 60 0.900
note 8 1.00000 1.00000 67 0.900
timeline 1 rate 128/15 next 120
track 118 midi 0 0 0 0 Synth
clip 113 118 midi 0 3750000 0 3750000 0 0 0.00 0.000 8 0 0 8 Synth
P
}
fx() {
	cat <<P
dawthing 1 bpm 128.000 chan 9 sound 9
chan 0 3 0 0 0 0.000 0.000 0 0 0.000 0 Master
chan 1 0 0 1 1 -9.000 0.000 0 0 0.000 0 Kick
clap 1 1 $1 - -
lane 1 1
sound 1 1 0 0 0.0000 0.0000 0.0000 0.0000 100.0000 0.0000 0.0000 0.0000 47.0000 30.0000 42.0000 430.0000 40.0000 6.0000 Kick
timeline 1 rate 128/15 next 120
track 1 audio 0 0 0 0 Kick
clip 6 1 audio 0 468750 0 708000 0 0 0.00 0.000 1 0 0 1 Kick
P
}
check() {
	kind=$1 id=$2
	f=$(printf '%s' "$id" | tr -c 'A-Za-z0-9._-' '_')
	$kind "$id" > "$out/$f.dawthing"
	# a plugin that hangs is a failure, not the end of the run
	log=$(perl -e 'alarm 120; exec @ARGV' "$bin" render "$out/$f.wav" "$out/$f.dawthing" 2>&1 </dev/null || echo "render failed or hung: $?")
	peak=$(printf '%s\n' "$log" | sed -n 's/.*peak \(-*[0-9.inf]*\) dBFS.*/\1/p')
	if printf '%s\n' "$log" | grep -q "not installed\|cannot load\|failed"; then
		echo "FAIL $id: $(printf '%s' "$log" | tr '\n' ' ')"; fail=1
	elif [ -z "$peak" ] || [ "$peak" = "-inf" ] || awk "BEGIN{exit !($peak < -70)}"; then
		echo "FAIL $id: silent (peak ${peak:-none}) $(printf '%s' "$log" | tr '\n' ' ')"; fail=1
	else
		echo "ok   $id: peak $peak dBFS"
	fi
}
for id in $INSTRUMENTS; do check inst "$id"; done
for id in $EFFECTS; do check fx "$id"; done
if [ -n "$filter" ]; then
	perl -e 'alarm 120; exec @ARGV' "$bin" plugins 2>/dev/null | grep -v '^CLAP' | grep -E "$filter" > "$out/formats.txt"
	while IFS="$(printf '\t')" read -r format kind id name; do
		echo "# $format $kind $name"
		[ "$kind" = instrument ] && check inst "$id" || check fx "$id"
	done < "$out/formats.txt"
fi
exit $fail
