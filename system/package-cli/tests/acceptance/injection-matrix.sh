#!/bin/sh
# Usage: injection-matrix.sh PACKAGE CAS STORE CANDIDATE TREE WORK [PAIR-STORE PAIR-CANDIDATE PAIR-TREE]
# Without a pair the script covers the real distribution alone. The full form
# also tests a merged root and candidate.
set -eu
[ "$#" -eq 6 ] || [ "$#" -eq 9 ] || { sed -n '2p' "$0" >&2; exit 2; }
command -v strace > /dev/null || { echo 'FAIL injection matrix: strace is required' >&2; exit 1; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
package=$1 cas=$2 store=$3 ref=$4 tree=$5 work=$6
shift 6
export LC_ALL=C
mkdir "$work"
work=$(realpath -- "$work")
start=$(date +%s)

# File and descriptor syscalls, plus the umask calls surrounding mkdir.
# No implementation syscall names/counts are used to pick the occurrences.
trace_filter='%file,%desc,umask'
die() { printf 'FAIL injection matrix: %s\n' "$*" >&2; exit 1; }
trace() (
    path=$1; shift
    strace -f -qq -yy -s 4096 -o "$path" -e "trace=$trace_filter" "$@"
)

installations() (
    label=$1 store=$2 ref=$3 tree=$4
    d=$work/$label
    mkdir -p "$d/normal" || die "$label evidence directory"
    trace "$d/normal.trace" env -i "$package" install --store "$store" --candidate "$ref" \
        --root "$d/normal/root" > "$d/normal.out" 2> "$d/normal.err" ||
        { cat "$d/normal.err" >&2; die "$label normal run"; }
    perl "$here/read-injection-sites.pl" "$d/normal.trace" '/.root.hlab-package-work.' sites "$store" > "$d/sites" ||
        die "$label injection site discovery"
    initial_open=$(perl "$here/read-injection-sites.pl" "$d/normal.trace" '/.root.hlab-package-work.' staging-open) ||
        die "$label first staging open discovery"
    failures=0
    while read -r call n site; do
        parent=$d/$call-$n
        mkdir "$parent" || die "$label evidence directory for $call[$n]"
        if ! sh "$here/inject-install.sh" "$package" "$cas" "$store" "$ref" "$tree" \
            "$parent/root" "$call" EIO "$n" "$parent.evidence" "$site" > "$parent.check" 2>&1; then
            cat "$parent.check" >&2
            printf 'FAIL %s %s[%s] (see %s.evidence)\n' "$label" "$call" "$n" "$parent" >&2
            failures=$((failures + 1))
        fi
    done < "$d/sites"
    printf 'Injection counts — %s: %s total, %s tree reads before staging, %s getdents64; %s failures\n' "$label" \
        "$(wc -l < "$d/sites")" "$(grep -c ' tree-read$' "$d/sites" || :)" \
        "$(grep -c '^getdents64 ' "$d/sites" || :)" "$failures"
    if [ "$(cat "$d/$initial_open.evidence/install.status")" != 1 ] ||
        [ -n "$(ls -A "$d/$initial_open")" ] ||
        ! grep -q '^error install .*: Input/output error$' "$d/$initial_open.evidence/install.err"; then
        die "$label first staging open ($initial_open): failure must leave neither root nor staging"
    fi
    printf 'PASS %s first staging open failure removed the newly created directory (%s)\n' "$label" "$initial_open"
    test "$failures" -eq 0
)

# Whether a line of the diagnostics FILE is "error system cannot remove PATH: REASON".
reported_residue() {
    awk -v start="error system cannot remove $1: " \
        'index($0, start) == 1 && length($0) > length(start) { found = 1 } END { exit !found }' "$2"
}

candidates() (
    d=$work/candidate
    mkdir -p "$d/ws/foundation/lang/modules" "$d/ws/system/fixture" "$d/private"
    printf '(ns build {:project "lang" :product "sexp-lang"})\n' > "$d/ws/foundation/lang/build.sexp"
    printf '(ns sexp-lang.core {:sexp-lang/core false})\n' > "$d/ws/foundation/lang/modules/core.sexp"
    printf '(ns build {:project "fixture" :product "fixture"})\n' > "$d/ws/system/fixture/build.sexp"
    cat > "$d/ws/system/fixture/package.sexp" <<'EOF'
(ns package (:require [package.native :as n]))
(def ^{:package/package true} meta-package
  (n/package "meta-package" {:build [] :commands [] :requires []}))
EOF
    cat > "$d/config" <<'EOF'
package-manager-config 1
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/lang
EOF
    "$cas" create "$d/store" 1 b3 none
    set -- env -i "$package" candidate --config "$d/config" --workspace "$d/ws" --revision inject \
        --platform x86_64-unknown-linux-gnu --hlab-build /unused-engine --build-config /unused-config \
        --store "$d/store" --index "$d/index" --scratch "$d/scratch" --trace "$d/build.trace" \
        --work "$d/private" fixture:meta-package
    # Trace the same warm path used by every injected run. With a cold store the
    # documented output and cleanup exceptions may leave newly published nodes.
    "$@" > "$d/warm.out" 2> "$d/warm.err" ||
        { cat "$d/warm.err" >&2; die 'candidate warm-up'; }
    trace "$d/normal.trace" "$@" > "$d/normal.out" 2> "$d/normal.err" ||
        { cat "$d/normal.err" >&2; die 'candidate normal run'; }
    cmp -s "$d/warm.out" "$d/normal.out" && test -z "$(ls -A "$d/private")" ||
        die 'candidate normal run changed output or left staging'
    find "$d/store/objects" -type f -print | sort > "$d/objects.before"
    perl "$here/read-injection-sites.pl" "$d/normal.trace" '/private/hlab-package.' > "$d/sites" ||
        die 'candidate injection site discovery'
    initial_open=$(perl "$here/read-injection-sites.pl" "$d/normal.trace" '/private/hlab-package.' staging-open) ||
        die 'candidate first staging open discovery'
    failures=0
    reported=0
    while read -r call n; do
        run=$d/$call-$n
        mkdir "$run" || die "candidate evidence directory for $call[$n]"
        status=0
        strace -f -qq -s 4096 -o "$run/trace" -e "trace=$call" -e "inject=$call:error=EIO:when=$n" \
            "$@" > "$run/out" 2> "$run/err" || status=$?
        printf '%s\n' "$status" > "$run/status"
        find "$d/store/objects" -type f -print | sort > "$run/objects.after"
        failed_run=no
        if ! grep -qF '(INJECTED)' "$run/trace" ||
            ! cmp -s "$d/objects.before" "$run/objects.after" ||
            { [ "$status" -ne 0 ] && [ "$status" -ne 1 ]; } ||
            { [ "$status" -eq 0 ] && ! cmp -s "$d/normal.out" "$run/out"; } ||
            { [ "$call" = getdents64 ] && {
                [ "$status" -ne 1 ] || [ -s "$run/out" ] ||
                    ! grep -Eq '^error (index|system) .*: Input/output error$' "$run/err"
            }; }; then
            printf 'FAIL candidate %s[%s]: status=%s, inspect %s\n' "$call" "$n" "$status" "$run" >&2
            failed_run=yes
        fi
        # "what cannot be removed is reported" (docs/cli.md, candidate): an entry
        # may stay only when the command failed and a line of the documented
        # form names that very path (package-manager's docs/candidates.md, "Running the engine").
        for entry in "$d/private"/.[!.]* "$d/private"/..?* "$d/private"/*; do
            [ -e "$entry" ] || [ -L "$entry" ] || continue
            if [ "$status" -ne 1 ] || ! reported_residue "$entry" "$run/err"; then
                printf 'FAIL candidate %s[%s]: status=%s left unreported staging %s\n' \
                    "$call" "$n" "$status" "$entry" >&2
                cat "$run/err" >&2
                failed_run=yes
            else
                reported=$((reported + 1))
            fi
            # Keep every injection isolated, whatever was left.
            { [ -d "$run/staging" ] || mkdir "$run/staging"; } && mv -- "$entry" "$run/staging/" ||
                die "cannot preserve candidate staging for $call[$n]"
        done
        if [ "$failed_run" = yes ]; then failures=$((failures + 1)); fi
    done < "$d/sites"
    printf 'Injection counts — candidate: %s total, %s getdents64; %s failures\n' \
        "$(wc -l < "$d/sites")" "$(grep -c '^getdents64 ' "$d/sites" || :)" "$failures"
    printf 'Injection matrix candidate: %s reported staging directories\n' "$reported"
    test "$(cat "$d/$initial_open/status")" = 1 &&
        grep -q '^error system .*: Input/output error$' "$d/$initial_open/err" ||
        die "candidate first staging open ($initial_open) did not fail"
    test ! -e "$d/$initial_open/staging" ||
        die "candidate first staging open ($initial_open) left the newly created directory"
    printf 'PASS candidate first staging open failure removed the newly created directory (%s)\n' "$initial_open"
    test "$failures" -eq 0
)

failed=0
installations distribution "$store" "$ref" "$tree" || failed=1
if [ "$#" -eq 3 ]; then
    installations shared-directory "$@" || failed=1
    candidates || failed=1
fi
printf 'Injection matrix duration: %ss\n' "$(($(date +%s) - start))"
exit "$failed"
