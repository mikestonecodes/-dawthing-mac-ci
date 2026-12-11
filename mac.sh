#!/usr/bin/env bash
# On the GitHub Mac (tools/ci/mac.yml): the Linux-built .app given its
# plugins (tools/mac_plugins.sh), signed ad hoc, every plugin heard through
# `dawthing render` (plugin_check.sh), the window booted and looked at, and
# the .dmg made. Everything it says goes to ci-out/, VERDICT first.
out="$PWD/ci-out"; mkdir -p "$out"
exec > >(tee "$out/ci.log") 2>&1
verdict () { echo "$1" > "$out/VERDICT"; echo "VERDICT: $1"; }
sw_vers; uname -m
defaults write com.apple.CrashReporter DialogType none
cat dawthing-app.zip.part* > app.zip && ditto -x -k app.zip . || { verdict "FAIL: the app did not unpack"; exit 1; }
APP="$PWD/dawthing.app" BIN="$PWD/dawthing.app/Contents/MacOS/dawthing"
otool -L "$BIN"

sh mac_plugins.sh "$APP/Contents/PlugIns/CLAP" 2>&1 | tee "$out/plugins.log"
ls -la "$APP/Contents/PlugIns/CLAP"
codesign --force --deep --sign - "$APP" && codesign --verify --deep --strict --verbose=2 "$APP" && echo "codesign: valid" || echo "codesign: INVALID"

sh mac_formats.sh 2>&1 | tee "$out/formats.log"
perl -e 'alarm 120; exec @ARGV' "$BIN" plugins > "$out/plugins.txt" 2>"$out/plugins.err"
fail=""
sh plugin_check.sh "$BIN" "$out/renders" 'Surge XT|Dexed|TAL|Apple: (AUDelay|AUMatrixReverb|DLSMusicDevice|AUBandpass)' 2>&1 | tee "$out/plugin_check.log"
grep -q '^FAIL' "$out/plugin_check.log" && fail="$fail plugins:$(grep -c '^FAIL' "$out/plugin_check.log")"
for f in VST3 VST2 AU; do grep -q "^$f" "$out/plugins.txt" || fail="$fail no-$f"; done
rm -f "$out"/renders/*.wav

# /tmp/click x y: the left button at that point of the screen; /tmp/key code: one key
cat > /tmp/click.swift <<'SWIFT'
import CoreGraphics
import Foundation
let a = CommandLine.arguments
let p = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(150000)
for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(100000) }
SWIFT
cat > /tmp/key.swift <<'SWIFT'
import CoreGraphics
import Foundation
let k = CGKeyCode(Int(CommandLine.arguments[1])!)
for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: d)?.post(tap: .cghidEventTap); usleep(120000) }
SWIFT
swiftc -o /tmp/click /tmp/click.swift && swiftc -o /tmp/key /tmp/key.swift

# The window, on a project whose kick goes through a plugin of each format.
pick() { awk -F'\t' -v f="$1" -v n="$2" '$1==f && $4 ~ n {print $3; exit}' "$out/plugins.txt"; }
{
	echo "dawthing 1 bpm 128.000 chan 9 sound 9"
	echo "chan 0 3 0 0 0 0.000 0.000 0 0 0.000 0 Master"
	echo "chan 1 0 0 1 1 -9.000 0.000 0 0 0.000 0 Kick"
	for id in org.surge-synth-team.surge-xt-fx "$(pick VST3 'TAL')" "$(pick VST2 'TAL')" "$(pick AU 'AUDelay')"; do
		[ -n "$id" ] && echo "clap 1 1 $id - -"
	done
	echo "lane 1 1"
	echo "sound 1 1 0 0 0.0000 0.0000 0.0000 0.0000 100.0000 0.0000 0.0000 0.0000 47.0000 30.0000 42.0000 430.0000 40.0000 6.0000 Kick"
	echo "timeline 1 rate 128/15 next 120"
	echo "track 1 audio 0 0 0 0 Kick"
	echo "clip 6 1 audio 0 468750 0 708000 0 0 0.00 0.000 1 0 0 1 Kick"
} > "$out/gui.dawthing"
cat "$out/gui.dawthing"
perl -e 'alarm 120; exec @ARGV' "$BIN" render "$out/gui.wav" "$out/gui.dawthing" </dev/null 2>&1 | tee "$out/gui-render.log"; rm -f "$out/gui.wav"
( cd / && exec "$BIN" "$out/gui.dawthing" ) > "$out/app.out" 2>&1 &
pid=$!
sleep 20
screencapture -x "$out/screen-boot.png"
alive() { kill -0 $pid 2>/dev/null; }
if alive; then
	echo "app: still running 20 s in"
	. ./gui_steps.sh
	alive && echo "app: still running after input" || fail="$fail app-died-after-input"
	# what the window saved: every plugin's state, VST3's in dawthing's own wrapper
	grep -q '^clap 1 1 vst3:[^ ]* [^ ]* 44563353' "$out/gui.dawthing" || fail="$fail vst3-state"
	grep -q '^clap 1 1 au:[^ ]* [^ ]* 62706c697374' "$out/gui.dawthing" || fail="$fail au-state"
	kill $pid 2>/dev/null; sleep 2; kill -9 $pid 2>/dev/null
else
	wait $pid; echo "app: died (exit $?)"; fail="$fail app-died"
fi
for d in "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports; do
	find "$d" -name '*dawthing*' -exec cp {} "$out/" \; 2>/dev/null
done

# The dmg: the app beside a link to /Applications.
stage=$(mktemp -d); ditto "$APP" "$stage/dawthing.app"; ln -s /Applications "$stage/Applications"
# GitHub's Macs sometimes answer "Resource busy" to a first create, with a
# run that had passed everything else.
for try in 1 2 3 4 5; do
	hdiutil create -volname dawthing -srcfolder "$stage" -ov -format UDZO -fs HFS+ dawthing.dmg && break
	rm -f dawthing.dmg; sleep $((try * 5))
done
ls -la dawthing.dmg
shasum -a 256 dawthing.dmg | tee "$out/dawthing.dmg.sha256"
mkdir -p "$out/dmg" && split -b 90m dawthing.dmg "$out/dmg/dawthing.dmg.part"
if [ -z "$fail" ] && [ -f dawthing.dmg ]; then verdict "PASS: plugins heard in every format, window booted and took input, dmg made"
else verdict "FAIL:$fail"; [ -f dawthing.dmg ] || verdict "FAIL:$fail no-dmg"; exit 1; fi
