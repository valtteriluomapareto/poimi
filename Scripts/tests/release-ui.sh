#!/usr/bin/env bash
# Run from any directory on macOS with the iOS 26 simulator used by Scripts/poimi.sh.
# --pending holds picks before disk persistence to probe a reset immediately after a tap.
# Only uses the isolated control store. Inspect PNGs under build/ before sign-off.
set -euo pipefail
cd "$(dirname "$0")/../.."
p=Scripts/poimi.sh
device=()
pending=false
for option in "$@"; do
    case "$option" in
        --ipad) device=(--ipad) ;;
        --pending) pending=true ;;
        *) echo "Usage: $0 [--ipad] [--pending]" >&2; exit 2 ;;
    esac
done
mkdir -p build
out="$(mktemp -d "$PWD/build/release-ui.XXXXXX")"
echo "Release checks: $out"

step() {
    local action="$1"
    shift
    "$p" send "$action" >/dev/null
    "$p" wait 'idle == true' "$@"
}

reset_dialog() {
    local screen="$1" count="$2"
    step '{"type":"ui.present","modal":"confirmReset","album":"album-1"}' \
        "nav.screen == $screen" 'nav.sheet == confirmReset' 'nav.sheetAlbum == album-1'
    "$p" shot "$out/$POIMI_LANGUAGE-$screen-$count.png"
    step '{"type":"ui.dismiss"}' 'nav.sheet == null' "albums.album-1.picked == $count"
}

for POIMI_LANGUAGE in en fi; do
    export POIMI_LANGUAGE
    "$p" launch --fixture empty-library ${device[@]+"${device[@]}"}
    "$p" fixture library.addPhotos '{"day":"2025-01-06","count":2}'
    "$p" fixture library.addPhotos '{"day":"2025-01-07","count":3}'
    "$p" wait 'idle == true' 'nav.screen == albums'
    for count in 0 1 2; do
        "$p" wait "albums.album-1.picked == $count"
        reset_dialog albums "$count"
        step '{"type":"nav.openAlbum","album":"album-1"}' 'active.scan.candidates == 5'
        step '{"type":"nav.openSettings","album":"album-1"}' "active.selection.count == $count"
        reset_dialog settings "$count"
        step '{"type":"nav.back"}' 'nav.screen == overview'
        step '{"type":"nav.openReview","album":"album-1"}' 'nav.screen == review'
        if [ "$count" = 2 ]; then
            # One quiet cluster covers both days.
            step '{"type":"done.toggle","day":"2025-01-06"}' 'active.done.days == 2'
        else
            # Pick the first photo from each day in turn.
            if [ "$count" = 0 ]; then photo=a-0001; else photo=a-0003; fi
            step "{\"type\":\"selection.toggle\",\"photo\":\"$photo\"}" "active.selection.count == $((count+1))"
            # idle excludes the deliberately extended control-plane debounce.
            if [ "$pending" = false ]; then "$p" fixture flush; fi
            step '{"type":"nav.root"}' 'nav.screen == albums' "pending.selectionFlush == $pending"
        fi
    done
    "$p" fixture flush
    "$p" wait 'pending.selectionFlush == false' 'pending.doneFlush == false'
    "$p" relaunch --route overview:album-1
    "$p" wait 'idle == true' 'nav.screen == overview' 'active.scan.candidates == 5' \
        'active.done.days == 2' 'active.selection.count == 2'
    step '{"type":"nav.openExport"}' 'active.export.phase == done' 'active.export.total == 2' \
        'library.albumsCreated == 1'
    "$p" shot "$out/$POIMI_LANGUAGE-stats.png"
done
swift Scripts/tests/ReleaseScreens.swift "$out"
