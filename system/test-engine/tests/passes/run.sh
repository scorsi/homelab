#!/bin/sh
# Usage: run.sh ENGINE CONFIG TOOL WORK
set -eu
LC_ALL=C
export LC_ALL
umask 077

[ "$#" -eq 4 ] || { sed -n '2p' "$0" >&2; exit 2; }
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
for argument in "$@"; do
    case "$argument" in /*) ;; *) die "absolute path required: $argument";; esac
done
for command in strace perl timeout; do
    command -v "$command" >/dev/null || die "$command is required"
done
engine=$(realpath -e -- "$1") || die "cannot resolve engine: $1"
config=$(realpath -e -- "$2") || die "cannot resolve configuration: $2"
tool=$(realpath -e -- "$3") || die "cannot resolve cas-test-tool: $3"
[ -x "$engine" ] && [ -f "$config" ] && [ -x "$tool" ] ||
    die 'ENGINE and TOOL must be executable, and CONFIG must be a regular file'

here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
work=$(realpath -m -- "$4")
case "$work/" in "$repo/"*) die 'WORK must be outside the checkout';; esac
mkdir -p "$work"
t=$(mktemp -d "$work/test-passes.XXXXXXXX")
trap 'status=$?; if [ "$status" -ne 0 ]; then printf "Evidence: %s\n" "$t" >&2; fi' 0
trap 'exit 1' HUP INT TERM

mkdir "$t/ws" "$t/traces"
git -C "$repo" archive HEAD > "$t/head.tar"
tar -xf "$t/head.tar" -C "$t/ws"
env -i "$engine" store-create --store "$t/S" --layout-version 1 --algorithm b3 --encoding none \
    > "$t/store.out" 2> "$t/store.err" || die 'store creation'
env -i "$engine" build --config "$config" --workspace "$t/ws" --store "$t/S" --index "$t/I" \
    --scratch "$t/X" --trace "$t/traces/t" --out "$t/O" test-engine:passes \
    > "$t/build.out" 2> "$t/build.err" || die 'build test-engine:passes'
driver=$t/O/test-engine/passes/test
[ -x "$driver" ] || die "no restorable driver: $driver"

# Derive the names of all permissible store objects independently of the driver.
mkdir "$t/expected" "$t/payloads"
printf '\000\377payload' > "$t/payloads/result"
printf 'test-statement 1\nclass pass\n' > "$t/payloads/statement"
: > "$t/payloads/stderr"
printf 'ok\n' > "$t/payloads/stdout"
for file in "$t/payloads/"*; do
    id=$("$tool" hash-blob < "$file") || die "hash fixture $file"
    printf '%s\n' "$id" | grep -Eq '^b3:[0-9a-f]{64}$' || die "invalid hash for $file"
    [ ! -e "$t/expected/$id" ] || die "duplicate fixture blob $id"
    cp "$file" "$t/expected/$id"
done
printf 'begin publication\nend publication\n' > "$t/expected.publish"
printf 'hit\n' > "$t/expected.hit"
printf 'miss\n' > "$t/expected.miss"
perl -F'\t' -ane '
    if ($F[0] eq "publication") {
        die "duplicate publication vector\n" if $found++;
        print pack("H*", $F[1]);
    }
    END { die "missing publication vector\n" unless $found; }
' "$t/ws/system/test-engine/tests/vectors/pass-entry.tsv" > "$t/expected.entry"

new_case() {
    d=$t/$1
    fixture=$d/fixture
    mkdir -p "$fixture" || die "create fixture $fixture"
    timeout 15 "$driver" drive prepare "$fixture" > "$d/prepare.out" 2> "$d/prepare.err" ||
        die "initialize fixture $fixture"
}

trace_publish() {
    {
        timeout 15 strace -f -qq -yy -s 4096 -o "$d/trace" "$@" \
            "$driver" drive publish "$fixture"
    } > "$d/out" 2> "$d/err"
}

check_lookup() {
    expected=$1
    output=$2
    timeout 15 "$driver" drive lookup "$fixture" > "$d/$output.out" 2> "$d/$output.err" ||
        die "lookup errored or timed out in $fixture"
    cmp -s "$t/expected.$expected" "$d/$output.out" && [ ! -s "$d/$output.err" ] ||
        die "expected a complete $expected from lookup in $fixture"
}

check_layout() {
    perl "$here/check-layout.pl" "$fixture" "$t/expected" "$t/expected.entry" "$@" "$d/residue"
}

baseline() {
    new_case baseline
    trace_publish || die 'trace a successful publication'
    cmp -s "$t/expected.publish" "$d/out" && [ ! -s "$d/err" ] || die 'unexpected baseline output'
    check_lookup hit lookup
    check_layout hit no-staging > "$d/residue" && [ ! -s "$d/residue" ] ||
        die 'successful publication left residue'
    perl "$here/trace-sites.pl" baseline "$d/trace" "$fixture" > "$t/sites" 2> "$d/audit" ||
        { cat "$d/audit" >&2; die 'publication differs from the documented steps'; }
    [ -s "$t/sites" ] || die 'baseline produced no sites'
    cat "$d/audit"
}

inject() {
    operation=$1 call=$2 ordinal=$3
    new_case "$operation-$call-$ordinal"
    case "$operation" in
        error) action=error=EIO;;
        signal) action=signal=SIGKILL;;
    esac
    status=0
    trace_publish -e "inject=$call:$action:when=$ordinal" || status=$?
    printf '%s\n' "$status" > "$d/status"
    perl "$here/trace-sites.pl" "$operation" "$d/trace" "$fixture" "$call" "$ordinal" \
        > "$d/outcome" || die 'injection did not fire at the selected publication site'
    {
        IFS= read -r outcome &&
        IFS= read -r staging &&
        ! IFS= read -r extra
    } < "$d/outcome" || die 'missing or malformed trace outcome'
    case "$operation:$status" in
        error:0)
            [ "$outcome" = hit ] && cmp -s "$t/expected.publish" "$d/out" && [ ! -s "$d/err" ] ||
                die 'a publication that reported success must have committed'
            ;;
        error:1) ;;
        signal:137) ;;
        *) die "unexpected publication status: $status";;
    esac
    check_lookup "$outcome" lookup
    check_layout "$outcome" "$staging" > "$d/residue" || die 'invalid state after interruption'
    timeout 15 "$driver" drive publish "$fixture" > "$d/retry.out" 2> "$d/retry.err" ||
        die 'a new publication could not use the index'
    cmp -s "$t/expected.publish" "$d/retry.out" && [ ! -s "$d/retry.err" ] ||
        die 'unexpected retry output'
    check_lookup hit retry-lookup
    check_layout hit recovery > "$d/recovery" || die 'invalid state after retry'
}

baseline
printf 'PASS publication follows the documented commit and sync order\n'
passed=1 failed=0
while read -r call ordinal site; do
    for mode in error signal; do
        if (inject "$mode" "$call" "$ordinal"); then
            printf 'PASS %s at %s %s[%s]\n' "$mode" "$site" "$call" "$ordinal"
            passed=$((passed + 1))
        else
            printf 'FAIL %s at %s %s[%s]\n' "$mode" "$site" "$call" "$ordinal" >&2
            failed=$((failed + 1))
        fi
    done
done < "$t/sites"
printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ] || exit 1
rm -rf -- "$t"
