#!/usr/bin/env bash
#
# guard-selftests.sh
#
# Meta-tests for the CI guards (codebase-checkup Layer 0 / Layer 1 harness, issue #213).
#
# A guard is only trustworthy if it actually FAILS on a violation — a guard that
# silently stopped matching (a renamed path, a broken regex) would pass CI forever
# while the invariant rots. This proves each guard both PASSES a clean tree and
# FAILS an injected violation.
#
# Each guard resolves its repo root from its own location (SCRIPT_DIR/..) and scans
# fixed subpaths, so we copy the guard into a throwaway temp skeleton, drop clean /
# violation fixtures beside it, and assert the exit code. The real repo tree is never
# touched (no violation is ever committed — the review's Layer-1 safety note).
#
#     ./Scripts/tests/guard-selftests.sh
#
# Exit 0 iff every guard passes-clean AND fails-on-violation.
#
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GUARDS_DIR="${REPO_ROOT}/Scripts"
fails=0
tmpdirs=()
cleanup() { for d in "${tmpdirs[@]:-}"; do [ -n "${d}" ] && rm -rf "${d}"; done; }
trap cleanup EXIT

# skeleton <guard>  →  prints a fresh temp dir with Scripts/<guard> copied in.
skeleton() {
    local guard="$1" dir
    dir="$(mktemp -d "${TMPDIR:-/tmp}/checkup-guard.XXXXXX")"
    tmpdirs+=("${dir}")
    mkdir -p "${dir}/Scripts"
    cp "${GUARDS_DIR}/${guard}" "${dir}/Scripts/${guard}"
    printf '%s' "${dir}"
}

# assert <desc> <dir> <guard> <zero|nonzero>  →  run the guard in its skeleton, check exit.
assert() {
    local desc="$1" dir="$2" guard="$3" want="$4" code
    ( "${dir}/Scripts/${guard}" ) >/dev/null 2>&1
    code=$?
    local ok=0
    case "${want}" in
        zero)    [ "${code}" -eq 0 ] && ok=1 ;;
        nonzero) [ "${code}" -ne 0 ] && ok=1 ;;
    esac
    if [ "${ok}" -eq 1 ]; then
        echo "  PASS  ${desc} (exit ${code})"
    else
        echo "  FAIL  ${desc} (exit ${code}, wanted ${want})"
        fails=$((fails + 1))
    fi
}

echo "== check-curation-boundary.sh =="
d="$(skeleton check-curation-boundary.sh)"; mkdir -p "${d}/Curation/Sources"
printf 'import Foundation\npublic let clean = 1\n' > "${d}/Curation/Sources/Clean.swift"
assert "clean domain passes" "${d}" check-curation-boundary.sh zero
printf 'import UIKit\npublic let bad = 1\n' > "${d}/Curation/Sources/BadImport.swift"
assert "forbidden import fails" "${d}" check-curation-boundary.sh nonzero
rm -f "${d}/Curation/Sources/BadImport.swift"
printf 'import Foundation\n@MainActor final class Bad {}\n' > "${d}/Curation/Sources/BadActor.swift"
assert "@MainActor fails" "${d}" check-curation-boundary.sh nonzero
rm -f "${d}/Curation/Sources/BadActor.swift"
printf 'import MapKit\npublic let m = 1\n' > "${d}/Curation/Sources/BadMapKit.swift"
assert "forbidden MapKit import fails" "${d}" check-curation-boundary.sh nonzero

echo "== check-liquid-glass.sh =="
d="$(skeleton check-liquid-glass.sh)"; mkdir -p "${d}/App/PoimiApp"
printf 'import SwiftUI\nstruct V: View { var body: some View { Text("x") } }\n' > "${d}/App/PoimiApp/Clean.swift"
assert "clean UI passes" "${d}" check-liquid-glass.sh zero
printf 'import SwiftUI\nlet bg = Color.clear.background(.thinMaterial)\n' > "${d}/App/PoimiApp/BadMaterial.swift"
assert "material fallback fails" "${d}" check-liquid-glass.sh nonzero
rm -f "${d}/App/PoimiApp/BadMaterial.swift"
printf 'import SwiftUI\nlet gate = { if #available(iOS 27, *) { } }\n' > "${d}/App/PoimiApp/BadGate.swift"
assert "runtime #available gate fails" "${d}" check-liquid-glass.sh nonzero
rm -f "${d}/App/PoimiApp/BadGate.swift"
printf 'import SwiftUI\n@available(iOS 27, *) struct NewThing {}\n' > "${d}/App/PoimiApp/BadAvail.swift"
assert "@available attribute gate fails" "${d}" check-liquid-glass.sh nonzero

echo "== check-fake-release-isolation.sh =="
d="$(skeleton check-fake-release-isolation.sh)"; mkdir -p "${d}/App/PoimiApp"
printf '#if DEBUG\nstruct FakeThing {}\n#endif\n' > "${d}/App/PoimiApp/FakeThing.swift"
assert "DEBUG-gated fake passes" "${d}" check-fake-release-isolation.sh zero
printf 'struct FakeThing {}\n' > "${d}/App/PoimiApp/FakeThing.swift"
assert "ungated fake fails" "${d}" check-fake-release-isolation.sh nonzero
rm -f "${d}/App/PoimiApp/FakeThing.swift"
printf 'let args = ["-PoimiUseFakeLibrary"]\n' > "${d}/App/PoimiApp/Launch.swift"
assert "ungated -Poimi flag fails" "${d}" check-fake-release-isolation.sh nonzero
rm -f "${d}/App/PoimiApp/Launch.swift"
# Control plane (#296): whole-file gating, not "a #if DEBUG somewhere".
mkdir -p "${d}/App/PoimiApp/Control"
printf '//\n//  ControlThing.swift\n//\n#if DEBUG\nstruct ControlThing {}\n#endif\n' > "${d}/App/PoimiApp/Control/ControlThing.swift"
assert "whole-file-gated control source passes" "${d}" check-fake-release-isolation.sh zero
printf 'struct Leaks {}\n#if DEBUG\nstruct ControlThing {}\n#endif\n' > "${d}/App/PoimiApp/Control/ControlThing.swift"
assert "control code above the gate fails" "${d}" check-fake-release-isolation.sh nonzero
printf '#if DEBUG\nstruct ControlThing {}\n#endif\nstruct Leaks {}\n' > "${d}/App/PoimiApp/Control/ControlThing.swift"
assert "control code below the gate fails" "${d}" check-fake-release-isolation.sh nonzero
printf 'struct ControlThing {}\n' > "${d}/App/PoimiApp/Control/ControlThing.swift"
assert "ungated control source fails" "${d}" check-fake-release-isolation.sh nonzero

echo "== check-no-grouping-in-views.sh =="
d="$(skeleton check-no-grouping-in-views.sh)"; mkdir -p "${d}/App/PoimiApp"
printf 'import SwiftUI\nstruct FooView: View { var body: some View { Text("x") } }\n' > "${d}/App/PoimiApp/FooView.swift"
assert "view without grouping passes" "${d}" check-no-grouping-in-views.sh zero
printf 'import SwiftUI\nstruct BarView: View { let g = DayGrouping.groups(for: []) }\n' > "${d}/App/PoimiApp/BarView.swift"
assert "grouping in a view fails" "${d}" check-no-grouping-in-views.sh nonzero

echo "== check-photos-sacrosanct.sh =="
d="$(skeleton check-photos-sacrosanct.sh)"; mkdir -p "${d}/App/PoimiApp"
printf 'import Photos\nlet r = PHAssetCollectionChangeRequest()\nfunc go() { r.addAssets([] as NSArray) }\n' > "${d}/App/PoimiApp/Export.swift"
assert "additive export passes" "${d}" check-photos-sacrosanct.sh zero
printf 'import Photos\nlet r = PHAssetCollectionChangeRequest()\nfunc bad() { r.removeAssets([] as NSArray) }\n' > "${d}/App/PoimiApp/BadRemove.swift"
assert "removeAssets fails" "${d}" check-photos-sacrosanct.sh nonzero
rm -f "${d}/App/PoimiApp/BadRemove.swift"
printf 'import Photos\nfunc bad() { PHAssetChangeRequest.deleteAssets([] as NSArray) }\n' > "${d}/App/PoimiApp/BadDelete.swift"
assert "deleteAssets fails" "${d}" check-photos-sacrosanct.sh nonzero

echo "== check-migration-defaults.sh =="
# Defaults whose original backfill predates the 1.0.2 migration fixture (#290).
d="$(skeleton check-migration-defaults.sh)"; mkdir -p "${d}/App/PoimiApp/Persistence"
model="${d}/App/PoimiApp/Persistence/CurationProject.swift"
printf 'var includeVideos: Bool = false\nvar locationEnabled: Bool = true\n' > "${model}"
assert "remaining shipped defaults pass" "${d}" check-migration-defaults.sh zero
printf 'var includeVideos: Bool = true\nvar locationEnabled: Bool = true\n' > "${model}"
assert "includeVideos flipped to true fails" "${d}" check-migration-defaults.sh nonzero
printf 'var includeVideos: Bool = false\nvar locationEnabled: Bool = false\n' > "${model}"
assert "locationEnabled flipped to false fails" "${d}" check-migration-defaults.sh nonzero
printf 'var includeVideos: Bool { false }\nvar locationEnabled: Bool = true\n' > "${model}"
assert "stored property turned computed fails" "${d}" check-migration-defaults.sh nonzero

echo "== check-changelog.sh =="
# The guard reads TWO inputs: MARKETING_VERSION from project.pbxproj + the CHANGELOG.md section.
# So each fixture is a PAIR — a synthetic pbxproj (one MARKETING_VERSION line, matching the
# check-version.sh extractor) + a CHANGELOG variant. The version is 1.0.1 throughout.
d="$(skeleton check-changelog.sh)"; mkdir -p "${d}/App/PoimiApp.xcodeproj"
printf '\t\t\t\tMARKETING_VERSION = 1.0.1;\n' > "${d}/App/PoimiApp.xcodeproj/project.pbxproj"
printf '# Changelog\n\n## [Unreleased]\n\n## [1.0.1]\n### Fixed\n- x\n' > "${d}/CHANGELOG.md"
assert "bare '## [1.0.1]' passes" "${d}" check-changelog.sh zero
printf '# Changelog\n\n## [1.0.1] — 2026-08-07\n### Fixed\n- x\n' > "${d}/CHANGELOG.md"
assert "dated '## [1.0.1] — date' passes" "${d}" check-changelog.sh zero
printf '# Changelog\n\n## [Unreleased]\n### Fixed\n- x\n' > "${d}/CHANGELOG.md"
assert "no matching section fails" "${d}" check-changelog.sh nonzero
printf '# Changelog\n\n## [Unreleased]\n- prep for [1.0.1] release\n' > "${d}/CHANGELOG.md"
assert "version only in prose (not a heading) fails" "${d}" check-changelog.sh nonzero
printf '# Changelog\n\n## [1.0.10]\n### Fixed\n- x\n' > "${d}/CHANGELOG.md"
assert "prefix '## [1.0.10]' does not satisfy 1.0.1" "${d}" check-changelog.sh nonzero
rm -f "${d}/CHANGELOG.md"
assert "missing CHANGELOG.md fails" "${d}" check-changelog.sh nonzero

echo "== check-ipa-sdk.py =="
python3 "${GUARDS_DIR}/tests/test_ipa_sdk.py" || fails=$((fails + 1))

echo
if [ "${fails}" -eq 0 ]; then
    echo "OK: all guard self-tests passed (each guard passes clean + fails on a violation)."
    exit 0
fi
echo "FAIL: ${fails} guard self-test assertion(s) failed."
exit 1
