#!/bin/sh
# Usage: injection-matrix.sh PACKAGE CAS STORE CANDIDATE TREE WORK [PAIR-STORE PAIR-CANDIDATE PAIR-TREE]
# Without a pair the script covers the real distribution alone (including on a
# pre-fix executable). The full form also tests a merged root and candidate.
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
    mkdir -p "$d/normal"
    trace "$d/normal.trace" env -i "$package" install --store "$store" --candidate "$ref" \
        --root "$d/normal/root" > "$d/normal.out" 2> "$d/normal.err" ||
        { cat "$d/normal.err" >&2; die "$label normal run"; }
    perl "$here/read-injection-sites.pl" "$d/normal.trace" '/.root.hlab-package-work.' > "$d/sites" ||
        die "$label injection site discovery"
    initial_open=$(perl "$here/read-injection-sites.pl" "$d/normal.trace" '/.root.hlab-package-work.' staging-open) ||
        die "$label first staging open discovery"
    failures=0
    while read -r call n; do
        parent=$d/$call-$n
        mkdir "$parent"
        if ! sh "$here/inject-install.sh" "$package" "$cas" "$store" "$ref" "$tree" \
            "$parent/root" "$call" EIO "$n" "$parent.evidence" > "$parent.check" 2>&1; then
            cat "$parent.check" >&2
            printf 'FAIL %s %s[%s] (see %s.evidence)\n' "$label" "$call" "$n" "$parent" >&2
            failures=$((failures + 1))
        fi
    done < "$d/sites"
    printf 'Injection counts — %s: %s total, %s getdents64; %s failures\n' "$label" \
        "$(wc -l < "$d/sites")" "$(grep -c '^getdents64 ' "$d/sites" || :)" "$failures"
    if [ "$(cat "$d/$initial_open.evidence/install.status")" != 1 ] ||
        [ -n "$(ls -A "$d/$initial_open")" ] ||
        ! grep -q '^error install .*: Input/output error$' "$d/$initial_open.evidence/install.err"; then
        die "$label first staging open ($initial_open): failure must leave neither root nor staging"
    fi
    printf 'PASS %s first staging open failure removed the newly created directory (%s)\n' "$label" "$initial_open"
    test "$failures" -eq 0
)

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
    # This candidate already exists on every injected run. With a cold store
    # the documented output and cleanup exceptions may leave published nodes.
    trace "$d/normal.trace" "$@" > "$d/normal.out" 2> "$d/normal.err" ||
        { cat "$d/normal.err" >&2; die 'candidate normal run'; }
    find "$d/store/objects" -type f -print | sort > "$d/objects.before"
    perl "$here/read-injection-sites.pl" "$d/normal.trace" '/private/hlab-package.' > "$d/sites" ||
        die 'candidate injection site discovery'
    initial_open=$(perl "$here/read-injection-sites.pl" "$d/normal.trace" '/private/hlab-package.' staging-open) ||
        die 'candidate first staging open discovery'
    failures=0
    while read -r call n; do
        run=$d/$call-$n
        mkdir "$run"
        status=0
        strace -f -qq -s 4096 -o "$run/trace" -e "trace=$call" -e "inject=$call:error=EIO:when=$n" \
            "$@" > "$run/out" 2> "$run/err" || status=$?
        printf '%s\n' "$status" > "$run/status"
        find "$d/store/objects" -type f -print | sort > "$run/objects.after"
        if ! grep -qF '(INJECTED)' "$run/trace" ||
            ! cmp -s "$d/objects.before" "$run/objects.after" ||
            { [ "$status" -eq 0 ] && ! cmp -s "$d/normal.out" "$run/out"; }; then
            printf 'FAIL candidate %s[%s]: status=%s, inspect %s\n' "$call" "$n" "$status" "$run" >&2
            failures=$((failures + 1))
        fi
        if [ -n "$(ls -A "$d/private")" ]; then
            # Keep the stronger cleanup assertion for candidate. Distinguish a
            # reported cleanup failure (permitted by the CLI contract) from a
            # silent leftover so the result does not conflate the two.
            printf 'FAIL candidate %s[%s]: status=%s left staging under --work\n' "$call" "$n" "$status" >&2
            cat "$run/err" >&2
            failures=$((failures + 1))
            # Keep every injection isolated even when the previous command left staging.
            for entry in "$d/private"/hlab-package.*; do
                [ -e "$entry" ] || continue
                mv -- "$entry" "$run/"
            done
        fi
    done < "$d/sites"
    printf 'Injection counts — candidate: %s total, %s getdents64; %s failures\n' \
        "$(wc -l < "$d/sites")" "$(grep -c '^getdents64 ' "$d/sites" || :)" "$failures"
    test "$(cat "$d/$initial_open/status")" = 1 &&
        grep -q '^error system .*: Input/output error$' "$d/$initial_open/err" ||
        die "candidate first staging open ($initial_open) did not fail"
    test -z "$(find "$d/$initial_open" -mindepth 1 -maxdepth 1 -type d -print)" ||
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
