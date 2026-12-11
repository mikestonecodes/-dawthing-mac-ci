#!/bin/sh
# The macOS builds of the CLAP plugins vendor/clap/ carries for Linux, under
# the same file names, so a Mac build of dawthing finds the same set.
#
#   sh tools/mac_plugins.sh OUTDIR
#
# Runs on macOS only (hdiutil, pkgutil, ditto). Nothing in a download is ever
# run: a .pkg is expanded with pkgutil --expand-full, never installed, so no
# installer script fires and nothing lands in /Library. A plugin that cannot
# be had is reported as "mac_plugins: MISSING <name>: <why>" and the rest go
# on; the script exits 0 once it has tried them all.
#
# URLs are pinned to the versions in vendor/clap/README.md. Three of them sit
# on release tags their projects rebuild in place (Airwindows' DAWPlugin,
# Monique's Nightly, Odin 2's NightlyDevel), where a rebuild deletes the old
# asset; only for those, a pinned URL that has gone is replaced by the tag's
# current asset, and the summary says so.
set -u
set -f

if [ $# -ne 1 ]; then
	echo "usage: sh tools/mac_plugins.sh OUTDIR" >&2
	exit 2
fi
mkdir -p "$1" || exit 2
out=$(cd "$1" && pwd)
work=$(mktemp -d /tmp/mac_plugins.XXXXXX) || exit 2
mounts=$work/mounts
: >"$mounts"
landed=$work/landed
: >"$landed"
missing=$work/missing
: >"$missing"
notes=$work/notes
: >"$notes"

detach_all() {
	while IFS= read -r mp <&3; do
		hdiutil detach "$mp" -force >/dev/null 2>&1 </dev/null
	done 3<"$mounts"
	: >"$mounts"
}
trap 'detach_all; rm -rf "$work"' EXIT
trap 'exit 1' INT TERM HUP

miss() {
	echo "mac_plugins: MISSING $1: $2"
	printf '%s: %s\n' "$1" "$2" >>"$missing"
}

note() {
	echo "mac_plugins: note: $1"
	printf '%s\n' "$1" >>"$notes"
}

fetch() {
	curl -fL -sS --retry 3 --retry-delay 5 --connect-timeout 30 -o "$2" "$1" </dev/null
}

# A rebuilt rolling tag keeps its name but not its asset's, so the asset is
# looked up by pattern; GITHUB_TOKEN, when the runner has one, keeps the
# unauthenticated rate limit (shared by every job on the runner's IP) out of it.
current_asset() {
	if [ -n "${GITHUB_TOKEN:-}" ]; then
		curl -fsS -H "Authorization: Bearer $GITHUB_TOKEN" "https://api.github.com/repos/$1/releases/tags/$2" </dev/null
	else
		curl -fsS "https://api.github.com/repos/$1/releases/tags/$2" </dev/null
	fi | grep -o '"browser_download_url": *"[^"]*"' | sed 's/.*"\(https:[^"]*\)"/\1/' |
		grep -E "/$3\$" | head -1
}

# A license agreement on a .dmg makes attach ask; `yes` agrees. Should attach
# still refuse, a converted copy carries no agreement to ask about.
attach() {
	mkdir -p "$2"
	if yes 2>/dev/null | PAGER=cat hdiutil attach -nobrowse -readonly -noverify -noautoopen -mountpoint "$2" "$1" >/dev/null 2>&1; then
		printf '%s\n' "$2" >>"$mounts"
		return 0
	fi
	hdiutil convert "$1" -format UDTO -o "$1.cdr" >/dev/null 2>&1 </dev/null || return 1
	if hdiutil attach -nobrowse -readonly -noverify -noautoopen -mountpoint "$2" "$1.cdr" >/dev/null 2>&1 </dev/null; then
		printf '%s\n' "$2" >>"$mounts"
		return 0
	fi
	return 1
}

unpack() {
	case $1 in
	*.zip) mkdir -p "$2" && ditto -x -k "$1" "$2" </dev/null ;;
	*.pkg) pkgutil --expand-full "$1" "$2" >/dev/null </dev/null ;;
	*.dmg) attach "$1" "$2" ;;
	*) return 1 ;;
	esac
}

# Installers nest (a .pkg in a .dmg, a .pkg in a .zip, component packages in
# a product package), so whatever archive turns up is opened in turn, a few
# levels down, until every wanted bundle is in sight. Bundles found on the way
# are not looked inside: a plugin's own resources may hold archives.
gather() {
	roots=$pdir/roots
	printf '%s\n' "$1" >"$roots"
	found=$pdir/found
	opened=$pdir/opened
	: >"$opened"
	n=0
	level=0
	while :; do
		: >"$found"
		while IFS= read -r r <&3; do
			find "$r" -maxdepth 10 -type d -name '*.clap' -prune -print 2>/dev/null >>"$found"
		done 3<"$roots"
		all=1
		IFS='|'
		for w in $wants; do
			grep -qiF "/$w" "$found" || all=0
		done
		unset IFS
		[ $all = 1 ] && return 0
		[ $level -ge 3 ] && return 0
		nested=$pdir/nested
		: >"$nested"
		while IFS= read -r r <&3; do
			find "$r" -maxdepth 6 \( -type d \( -name '*.clap' -o -name '*.app' -o -name '*.vst3' \
				-o -name '*.component' -o -name '*.vst' -o -name '*.aaxplugin' -o -name '*.lv2' \) -prune \) \
				-o \( -type f \( -name '*.pkg' -o -name '*.dmg' -o -name '*.zip' \) -print \) 2>/dev/null >>"$nested"
		done 3<"$roots"
		more=0
		while IFS= read -r a <&3; do
			grep -qxF "$a" "$opened" && continue
			printf '%s\n' "$a" >>"$opened"
			n=$((n + 1))
			case $a in
			*.zip) d=$pdir/x$n ;;
			*.pkg) d=$pdir/x$n ;;
			*.dmg) d=$pdir/m$n ;;
			esac
			if unpack "$a" "$d"; then
				printf '%s\n' "$d" >>"$roots"
				more=1
			else
				note "$name: could not open nested ${a##*/}"
			fi
		done 3<"$nested"
		[ $more = 0 ] && return 0
		level=$((level + 1))
	done
}

pick() {
	p=$(awk -v w="/$1" '{ if (length($0) >= length(w) && substr($0, length($0) - length(w) + 1) == w) { print; exit } }' "$found")
	if [ -z "$p" ]; then
		p=$(awk -v w="/$1" 'BEGIN { w = tolower(w) } { l = tolower($0); if (length(l) >= length(w) && substr(l, length(l) - length(w) + 1) == w) { print; exit } }' "$found")
	fi
	if [ -z "$p" ] && [ "$nwants" = 1 ] && [ "$(sort -u "$found" | wc -l | tr -d ' ')" = 1 ]; then
		p=$(head -1 "$found")
	fi
	printf '%s' "$p"
}

land() {
	src=$1 w=$2
	dst=$out/$w
	rm -rf "$dst"
	if ! ditto "$src" "$dst" </dev/null; then
		miss "$w" "copy from $asset failed"
		rm -rf "$dst"
		return
	fi
	xattr -cr "$dst" 2>/dev/null
	exe=$(plutil -extract CFBundleExecutable raw -o - "$dst/Contents/Info.plist" 2>/dev/null)
	ver=$(plutil -extract CFBundleShortVersionString raw -o - "$dst/Contents/Info.plist" 2>/dev/null)
	archs=$(lipo -archs "$dst/Contents/MacOS/${exe:-?}" 2>/dev/null)
	case " $archs " in
	*" arm64 "*) ;;
	"  ")
		note "$w: could not read its architectures; kept" ;;
	*)
		miss "$w" "$asset has no arm64 build of it (only: $archs)"
		rm -rf "$dst"
		return
		;;
	esac
	if codesign --verify --strict "$dst" >/dev/null 2>&1 </dev/null; then
		sig=$(codesign -dvv "$dst" 2>&1 </dev/null | sed -n 's/^Signature=adhoc$/ad-hoc signed/p;s/^Authority=\(Developer ID Application.*\)/\1/p' | head -1)
	else
		sig="bundle signature does not verify"
	fi
	[ "${src##*/}" != "$w" ] && note "$w: shipped as ${src##*/}, renamed"
	echo "mac_plugins: landed $w (${ver:-?}, ${archs:-?}, ${sig:-signed})"
	printf '%s\t%s\t%s\t%s\n' "$w" "${ver:-?}" "${archs:-?}" "${sig:-signed}" >>"$landed"
}

# plugin NAME URL ROLLING WANTS: ROLLING is "owner/repo tag asset-regex" for
# an asset on a tag rebuilt in place, else empty; WANTS are the bundle names,
# '|'-separated, exactly as in vendor/clap/.
plugin() {
	name=$1 url=$2 rolling=$3 wants=$4
	nwants=$(printf '%s' "$wants" | awk -F'|' '{ print NF }')
	pdir=$(mktemp -d "$work/p.XXXXXX")
	asset=${url##*/}
	echo "mac_plugins: $name: fetching $asset"
	if ! fetch "$url" "$pdir/$asset"; then
		if [ -z "$rolling" ]; then
			IFS='|'
			for w in $wants; do miss "$w" "download of $url failed"; done
			unset IFS
			rm -rf "$pdir"
			return
		fi
		set -- $rolling
		alt=$(current_asset "$1" "$2" "$3")
		if [ -z "$alt" ] || ! fetch "$alt" "$pdir/${alt##*/}"; then
			IFS='|'
			for w in $wants; do miss "$w" "$url is gone and tag $2 of $1 has no asset matching $3"; done
			unset IFS
			rm -rf "$pdir"
			return
		fi
		rm -f "$pdir/$asset"
		asset=${alt##*/}
		note "$name: pinned asset gone, used ${asset} (a different build from vendor/clap's)"
	fi
	if ! unpack "$pdir/$asset" "$pdir/top"; then
		IFS='|'
		for w in $wants; do miss "$w" "could not open $asset"; done
		unset IFS
		detach_all
		rm -rf "$pdir"
		return
	fi
	gather "$pdir/top"
	IFS='|'
	for w in $wants; do
		unset IFS
		src=$(pick "$w")
		if [ -z "$src" ]; then
			others=$(sed 's|.*/||' "$found" | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g')
			miss "$w" "not in $asset (it holds: ${others:-no .clap at all})"
		else
			land "$src" "$w"
		fi
		IFS='|'
	done
	unset IFS
	detach_all
	rm -rf "$pdir"
}

plugin "Surge XT" \
	"https://github.com/surge-synthesizer/releases-xt/releases/download/1.3.4/surge-xt-macos-1.3.4-pluginsonly.zip" \
	"" "Surge XT.clap|Surge XT Effects.clap"
plugin "Dexed" \
	"https://github.com/asb2m10/dexed/releases/download/v1.1.1/Dexed-1.1.1-macOS.zip" \
	"" "Dexed.clap"
plugin "ChowTape" \
	"https://github.com/jatinchowdhury18/AnalogTapeModel/releases/download/v2.11.4/ChowTapeModel-Mac-2.11.4.dmg" \
	"" "CHOWTapeModel.clap"
plugin "Dragonfly Reverb" \
	"https://github.com/michaelwillis/dragonfly-reverb/releases/download/3.2.10/dragonfly-reverb-3.2.10-macos-universal.dmg" \
	"" "DragonflyEarlyReflections.clap|DragonflyHallReverb.clap|DragonflyPlateReverb.clap|DragonflyRoomReverb.clap"
plugin "OB-Xf" \
	"https://github.com/surge-synthesizer/OB-Xf/releases/download/v1.0.3/ob-xf-macOS-v1.0.3.dmg" \
	"" "OB-Xf.clap"
plugin "Six Sines" \
	"https://github.com/baconpaul/six-sines/releases/download/v1.2.1/six-sines-macOS-2026-07-20-18ecb36.dmg" \
	"" "Six Sines.clap"
plugin "Odin 2" \
	"https://github.com/TheWaveWarden/odin2/releases/download/NightlyDevel/Odin2.4.1MacInstaller.pkg" \
	"TheWaveWarden/odin2 NightlyDevel Odin2[^/]*MacInstaller\\.pkg" "Odin2.clap"
plugin "Monique" \
	"https://github.com/surge-synthesizer/monique-monosynth/releases/download/Nightly/moniquemonosynth-macOS-2024-08-07-df7d339.dmg" \
	"surge-synthesizer/monique-monosynth Nightly moniquemonosynth-macOS-[^/]*\\.dmg" "MoniqueMonosynth.clap"
plugin "JC303" \
	"https://github.com/midilab/jc303/releases/download/v0.14.1/jc303-0.14.1-macos_universal-plugins.zip" \
	"" "JC303.clap"
plugin "Airwindows Consolidated" \
	"https://github.com/baconpaul/airwin2rack/releases/download/DAWPlugin/airwindows-consolidated-macOS-2026-12-06-d5f0b93.dmg" \
	"baconpaul/airwin2rack DAWPlugin airwindows-consolidated-macOS-[^/]*\\.dmg" "Airwindows Consolidated.clap"
plugin "TAL-Reverb-4" \
	"https://tal-software.com/downloads/plugins/TAL-Reverb-4-installer_macos.zip" \
	"" "TAL-Reverb-4.clap"

echo
echo "mac_plugins: $(wc -l <"$landed" | tr -d ' ') landed in $out:"
while IFS="$(printf '\t')" read -r w v a s <&3; do
	echo "  $w  $v  [$a]  $s"
done 3<"$landed"
if [ -s "$missing" ]; then
	echo "mac_plugins: $(wc -l <"$missing" | tr -d ' ') missing:"
	sed 's/^/  /' "$missing"
fi
if [ -s "$notes" ]; then
	echo "mac_plugins: notes:"
	sed 's/^/  /' "$notes"
fi
exit 0
