#!/bin/sh
# On the GitHub Mac: plugins in the formats dawthing does not bundle, put
# where Mac installers put them, to check the VST3, VST2 and AU hosts with:
# Surge XT's and Dexed's VST3s and AUs, TAL-Reverb-4's VST3 and VST2. Apple's
# own AUs (AUDelay, DLSMusicDevice...) come with the system.
set -u
lib="$HOME/Library/Audio/Plug-Ins"
mkdir -p "$lib/VST3" "$lib/VST" "$lib/Components"
t=$(mktemp -d)
get() { curl -fsSL --retry 3 --max-time 300 -o "$t/$2" "$1" || echo "mac_formats: MISSING $2"; }
get https://github.com/surge-synthesizer/releases-xt/releases/download/1.3.4/surge-xt-macos-1.3.4-pluginsonly.zip surge.zip
get https://github.com/asb2m10/dexed/releases/download/v1.1.1/Dexed-1.1.1-macOS.zip dexed.zip
get https://tal-software.com/downloads/plugins/TAL-Reverb-4-installer_macos.zip tal.zip
for z in surge dexed tal; do [ -f "$t/$z.zip" ] && mkdir -p "$t/$z" && ditto -x -k "$t/$z.zip" "$t/$z"; done
for p in $(cd "$t/tal" && find . -name '*.pkg' -maxdepth 2); do pkgutil --expand-full "$t/tal/$p" "$t/tal-x" 2>/dev/null && break; done
put() { find "$t" -name "$1" -maxdepth 8 -prune | while read -r b; do ditto "$b" "$2/$(basename "$b")" && echo "mac_formats: $(basename "$b") -> $2"; done; }
put '*.vst3' "$lib/VST3"
put '*.vst' "$lib/VST"
put '*.component' "$lib/Components"
xattr -cr "$lib" 2>/dev/null
rm -rf "$t"
# the AU registry reads Components again when its daemon starts
killall -9 AudioComponentRegistrar 2>/dev/null
sleep 3
perl -e 'alarm 120; exec @ARGV' auval -a 2>/dev/null | grep -E '^(aumu|aufx|aumf)' | head -40
