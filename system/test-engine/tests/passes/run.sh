#!/bin/sh
# Usage: run.sh ENGINE CONFIG TOOL WORK [WORKSPACE]
set -eu
LC_ALL=C
export LC_ALL
umask 077

[ "$#" -eq 4 ] || [ "$#" -eq 5 ] || { sed -n '2p' "$0" >&2; exit 2; }
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
for argument in "$@"; do
    case "$argument" in /*) ;; *) die "absolute path required: $argument";; esac
done
for command in strace perl timeout unshare mount umount; do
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

mkdir "$t/traces"
if [ "$#" -eq 5 ]; then
    workspace=$(realpath -e -- "$5") || die "cannot resolve workspace: $5"
else
    workspace=$t/ws
    mkdir "$workspace"
    git -C "$repo" archive HEAD > "$t/head.tar"
    tar -xf "$t/head.tar" -C "$workspace"
fi
env -i "$engine" store-create --store "$t/S" --layout-version 1 --algorithm b3 --encoding none \
    > "$t/store.out" 2> "$t/store.err" || die 'store creation'
env -i "$engine" build --config "$config" --workspace "$workspace" --store "$t/S" --index "$t/I" \
    --scratch "$t/X" --trace "$t/traces/t" --out "$t/O" test-engine:passes-probe \
    > "$t/build.out" 2> "$t/build.err" || die 'build test-engine:passes-probe'
driver=$t/O/test-engine/passes-probe/passes-probe
[ -x "$driver" ] || die "no trace driver: $driver"

key=1111111111111111111111111111111111111111111111111111111111111111
mkdir "$t/expected" "$t/expected/blobs" "$t/payloads"
printf '\000\377payload' > "$t/payloads/result"
printf 'previous\n' > "$t/payloads/previous"
printf 'test-statement 1\nclass pass\n' > "$t/payloads/statement"
: > "$t/payloads/stderr"
printf 'ok\n' > "$t/payloads/stdout"
for file in "$t/payloads/"*; do
    id=$("$tool" hash-blob < "$file") || die "hash fixture $file"
    printf '%s\n' "$id" | grep -Eq '^b3:[0-9a-f]{64}$' || die "invalid hash for $file"
    [ ! -e "$t/expected/blobs/$id" ] || die "duplicate fixture blob $id"
    cp "$file" "$t/expected/blobs/$id"
done
for mapping in publication:hit publication-before-replacement:previous; do
    vector=${mapping%:*}
    label=${mapping#*:}
    perl -ane '
        BEGIN { $vector = shift @ARGV; }
        if ($F[0] eq $vector) {
            die "duplicate vector $vector\n" if $found++;
            print pack("H*", $F[1]);
        }
        END { die "missing vector $vector\n" unless $found; }
    ' -F'\t' "$vector" "$workspace/system/test-engine/tests/vectors/pass-entry.tsv" \
        > "$t/expected/$label.entry" || die "load $vector"
done
printf 'begin opening\nend opening\nopened\n' > "$t/expected/open"
printf 'begin publication\nend publication\n' > "$t/expected/publish"
for answer in hit miss previous; do
    printf 'begin lookup\nend lookup\n%s\n' "$answer" > "$t/expected/$answer"
done

expect_output() {
    cmp -s "$t/expected/$1" "$d/$2.out" && [ ! -s "$d/$2.err" ] ||
        die "expected $1 from driver; see $d/$2.out and .err"
}

run_driver() {
    timeout 15 "$driver" drive "$1" "$fixture" > "$d/$2.out" 2> "$d/$2.err" ||
        die "$1 errored or timed out in $fixture (see $d/$2.err)"
}

layout() {
    perl "$here/check-layout.pl" "$fixture" "$t/expected" "$@"
}

new_case() {
    d=$t/$1
    fixture=$d/fixture
    index=$fixture/passes
    entry=$index/entries/11/$key
    action=$2
    before_index=whole before_entry=miss
    mkdir -p "$fixture" || die "create fixture $fixture"
    run_driver prepare prepare
    case "$action" in
        create)
            operation=open before_index=absent
            mkdir -m 700 "$fixture/passes.init.0" || die 'prepare an abandoned creation'
            : > "$fixture/passes.init.0/format" || die 'prepare an abandoned format'
            ;;
        *)
            run_driver open setup-open
            expect_output open setup-open
            case "$action" in
                open)
                    operation=open before_index=partial
                    rmdir "$index/entries" "$index/tmp" || die 'evict both index directories'
                    ;;
                publish|replace)
                    operation=publish
                    if [ "$action" = replace ]; then
                        run_driver replace-seed seed
                        expect_output publish seed
                        before_entry=previous
                    fi
                    : > "$index/tmp/$key.0" || die 'prepare an abandoned entry'
                    ;;
                lookup)
                    operation=lookup before_entry=hit
                    run_driver publish seed
                    expect_output publish seed
                    mkdir -m 700 "$fixture/passes.init.0" || die 'prepare an abandoned creation'
                    : > "$fixture/passes.init.0/format" || die 'prepare an abandoned format'
                    : > "$index/tmp/$key.0" || die 'prepare an abandoned entry'
                    ;;
                *) die "unknown case $action";;
            esac
            ;;
    esac
    layout "$before_index" "$before_entry" > "$d/before" || die 'invalid fixture before test'
}

trace_driver() {
    (
        # A mask different from 077 makes an incorrect restoration visible.
        umask 027
        # Trace all calls: a filtered trace could hide a call before restoration.
        timeout 15 strace -f -qq -yy -s 256 -o "$d/trace" "$@" \
            "$driver" drive "$operation" "$fixture"
    ) > "$d/trace.out" 2> "$d/trace.err"
}

after_lookup() {
    run_driver lookup "$2"
    expect_output "$1" "$2"
}

baseline() {
    matrix_case=$1
    new_case "baseline-$matrix_case" "$matrix_case"
    trace_driver || die "trace $matrix_case"
    if [ "$operation" = lookup ]; then expect_output hit trace; else expect_output "$operation" trace; fi
    after=$before_entry
    case "$matrix_case" in publish|replace) after=hit;; esac
    layout whole "$after" > "$d/after" || die 'invalid baseline layout'
    cmp -s "$d/before" "$d/after" || die 'successful operation changed abandoned staging'
    case "$matrix_case" in publish|replace) after_lookup hit independent-lookup;; esac
    perl "$here/trace-sites.pl" baseline "$matrix_case" "$d/trace" "$fixture" \
        > "$t/$matrix_case.sites" 2> "$d/audit"
    audit_status=$?
    cat "$d/audit"
    [ "$audit_status" -eq 0 ] && [ -s "$t/$matrix_case.sites" ]
}

interrupt() {
    matrix_case=$1 mode=$2 call=$3 ordinal=$4 step=$5
    new_case "$matrix_case-$mode-$call-$ordinal" "$matrix_case"
    case "$mode" in error) fault=error=EIO;; signal) fault=signal=SIGKILL;; esac
    status=0
    trace_driver -e "inject=$call:$fault:when=$ordinal" || status=$?
    printf '%s\n' "$status" > "$d/status"
    perl "$here/trace-sites.pl" "$mode" "$matrix_case" "$d/trace" "$fixture" \
        "$call" "$ordinal" "$step" > "$d/outcome" ||
        die "injection did not fire at $step $call[$ordinal]"
    {
        IFS= read -r commit && IFS= read -r abandoned && IFS= read -r path && ! IFS= read -r extra
    } < "$d/outcome" || die 'missing or malformed trace outcome'

    diagnostic=0
    expected_commit=uncommitted
    case "$matrix_case:$step" in
        create:N6|create:O3|create:O4|create:O5|publish:W[789]|replace:W[789])
            expected_commit=committed;;
    esac
    if [ "$commit" != "$expected_commit" ]; then
        printf 'FAIL %s at %s/%s: expected %s, trace shows %s\n' \
            "$matrix_case" "$step" "$call" "$expected_commit" "$commit" >&2
        diagnostic=1
    fi
    if [ "$mode" = signal ]; then
        [ "$status" -eq 137 ] || die "expected SIGKILL status, got $status"
    else
        printf 'error pass-index %s: Input/output error\n' "$path" > "$d/diagnostic"
        if [ "$status" -ne 1 ] || ! cmp -s "$d/diagnostic" "$d/trace.err"; then
            printf 'FAIL wrong status or diagnostic for %s/%s; see %s\n' "$step" "$call" "$d" >&2
            diagnostic=1
        fi
    fi

    index_state=$before_index answer=$before_entry
    if [ "$commit" = committed ]; then
        index_state=whole
        case "$matrix_case" in publish|replace) answer=hit;; esac
    fi
    layout "$index_state" "$answer" > "$d/after" || die 'invalid layout after interruption'
    if [ "$abandoned" = abandoned ]; then
        case "$matrix_case" in create) leftover=passes.init.1;; *) leftover=passes/tmp/$key.1;; esac
        awk -F '\t' -v path="$leftover" '$1 == path { print }' "$d/after" > "$d/new-staging" ||
            die 'list abandoned staging'
        [ "$(wc -l < "$d/new-staging")" -eq 1 ] || die "expected abandoned $leftover"
        awk -F '\t' -v path="$leftover" '$1 != path && index($1,path "/") != 1' \
            "$d/after" > "$d/old-staging" || die 'list pre-existing staging'
        cmp -s "$d/before" "$d/old-staging" || die 'interruption changed other staging'
    else
        cmp -s "$d/before" "$d/after" || die 'unexpected change in staging'
    fi

    case "$matrix_case" in
        publish|replace)
            after_lookup "$answer" separate-lookup
            run_driver publish retry
            expect_output publish retry
            after_lookup hit retry-lookup
            answer=hit
            ;;
        *)
            run_driver open retry
            expect_output open retry
            after_lookup "$answer" retry-lookup
            ;;
    esac
    layout whole "$answer" > "$d/recovered" || die 'invalid layout after retry'
    cmp -s "$d/after" "$d/recovered" || die 'recovery touched inert staging or left new residue'
    [ "$diagnostic" -eq 0 ]
}

oversized() {
    new_case oversized lookup
    run_driver expand expand
    size=$(stat -c %s "$entry") || die 'measure sparse entry'
    [ "$size" -eq 67108864 ] || die 'entry was not expanded to 64 MiB'
    status=0
    trace_driver || status=$?
    printf 'error pass-index-corrupt %s: trailing bytes\n' "$entry" > "$d/diagnostic"
    [ "$status" -eq 1 ] && cmp -s "$d/diagnostic" "$d/trace.err" ||
        die 'oversized entry did not report trailing bytes'
    perl "$here/trace-sites.pl" bounded oversized "$d/trace" "$fixture" \
        > "$d/bound.out" 2> "$d/bound.err" || { cat "$d/bound.err" >&2; die 'unbounded L2 read'; }
    cat "$d/bound.err"
}

mounted() {
    new_case "mounted-$1" lookup
    mountpoint=$index/entries/11
    if [ "$1" = entry ]; then
        mv "$entry" "$d/original-entry" || die 'set aside the regular entry'
        mkdir "$entry" || die 'prepare a directory at the entry name'
        mountpoint=$entry
    fi
    mkdir "$d/mount-source" || die 'prepare bind mount'
    status=0
    timeout 15 unshare -Urm --propagation private sh -eu -c '
        mount --bind "$1" "$2"
        trap '"'"'umount "$2"'"'"' 0
        "$3" drive lookup "$4"
    ' sh "$d/mount-source" "$mountpoint" "$driver" "$fixture" \
        > "$d/mount.out" 2> "$d/mount.err" || status=$?
    printf 'error pass-index %s: Invalid cross-device link\n' "$entry" > "$d/diagnostic"
    [ "$status" -eq 1 ] && cmp -s "$d/diagnostic" "$d/mount.err" || {
        cat "$d/mount.err" >&2
        die "expected a mount at $mountpoint to be refused as pass-index"
    }
}

interrupted_cleanup() {
    sync=$(awk -F '\t' '$1 == "fsync" && $3 == "W4" { print $2 }' "$t/publish.sites")
    [ -n "$sync" ] || die 'no W4 sync to fail'
    # First find cleanup on the failing path. It is absent from the success trace.
    new_case cleanup-ordinal publish
    status=0
    trace_driver -e "inject=fsync:error=EIO:when=$sync" || status=$?
    [ "$status" -eq 1 ] || die "unexpected status finding the cleanup: $status"
    removal=$(perl "$here/trace-sites.pl" cleanup-ordinal publish "$d/trace" "$fixture" - "$sync") ||
        die 'find the unlinkat of the provisional entry'

    new_case cleanup-interrupted publish
    status=0
    trace_driver -e "inject=fsync:error=EIO:when=$sync" \
        -e "inject=unlinkat:error=EINTR:when=$removal" || status=$?
    perl "$here/trace-sites.pl" cleanup-interrupted publish "$d/trace" "$fixture" "$removal" "$sync" ||
        die 'verify both faults reached the provisional entry'
    printf 'error pass-index %s: Input/output error\n' "$index/tmp/$key.1" > "$d/diagnostic"
    [ "$status" -eq 1 ] && cmp -s "$d/diagnostic" "$d/trace.err" ||
        die 'interrupted cleanup did not preserve the original publication error'
    after_lookup miss separate-lookup
    layout whole miss > "$d/after" || die 'invalid layout after interrupted cleanup'
    cmp -s "$d/before" "$d/after" || die 'provisional entry survived EINTR in unlinkat'
}

restrictive_umask() {
    case "$1" in
        create)
            new_case restrictive-create create
            expected=open answer=miss
            ;;
        new-shard|replacement)
            # Seed all the blobs with the usual umask to isolate index modes.
            new_case "restrictive-$1" lookup
            if [ "$1" = new-shard ]; then
                rm "$entry" && rmdir "$index/entries/11" || die 'evict entry and shard'
            fi
            expected=publish answer=hit
            ;;
    esac
    (umask 0200; timeout 15 "$driver" drive "$expected" "$fixture") \
        > "$d/restrictive.out" 2> "$d/restrictive.err" || {
        cat "$d/restrictive.err" >&2
        die "$expected failed with umask 0200"
    }
    expect_output "$expected" restrictive
    layout whole "$answer" > "$d/after" || die 'wrong index layout with umask 0200'
    after_lookup "$answer" separate-lookup
}

creation_race() {
    new_case creation-race create
    ordinal=$(awk -F '\t' '$3 == "N5" && $1 == "rename" { print $2 }' "$t/create.sites")
    [ -n "$ordinal" ] || die 'no creation rename to delay'
    trace_driver -e "inject=rename:delay_enter=4s:when=$ordinal" &
    first=$!
    trap 'wait "$first" 2>/dev/null || :' 0
    attempt=0
    until [ -d "$fixture/passes.init.1/tmp" ]; do
        attempt=$((attempt + 1))
        [ "$attempt" -le 400 ] && kill -0 "$first" 2>/dev/null || die 'creator did not reach N5'
        sleep .02
    done
    [ ! -e "$index" ] || die 'first creator did not wait at N5'
    run_driver open contender
    expect_output open contender
    wait "$first" || die 'first creator did not open the index made by its contender'
    trap - 0
    expect_output open trace
    grep -Eq 'rename\(.*\) += -1 (ENOTEMPTY|EEXIST)' "$d/trace" ||
        die 'neither creator raced at its rename'
    layout whole miss > "$d/after" || die 'invalid layout after competing creations'
    cmp -s "$d/before" "$d/after" || die 'losing creation left a new temporary directory'
}

passed=0 failed=0
test_case() {
    name=$1
    shift
    if ( "$@" ); then
        printf 'PASS %s\n' "$name"
        passed=$((passed + 1))
    else
        printf 'FAIL %s\n' "$name" >&2
        failed=$((failed + 1))
    fi
}

for case_name in create open publish replace lookup; do
    test_case "$case_name baseline follows reuse.md" baseline "$case_name"
    if [ -s "$t/$case_name.sites" ]; then
        tab=$(printf '\t')
        while IFS="$tab" read -r call ordinal step path; do
            for mode in error signal; do
                test_case "$case_name $mode at $step $call[$ordinal]" \
                    interrupt "$case_name" "$mode" "$call" "$ordinal" "$step"
            done
        done < "$t/$case_name.sites"
    fi
done
test_case 'two creators race at N5' creation_race
test_case 'lookup refuses a mount within the index' mounted shard
test_case 'lookup refuses a mount at the entry name' mounted entry
test_case 'publication retries interrupted removal of a provisional entry' interrupted_cleanup
test_case 'index creation sets exact modes with a restrictive umask' restrictive_umask create
test_case 'publication sets exact shard modes with a restrictive umask' restrictive_umask new-shard
test_case 'replacement sets the exact entry mode with a restrictive umask' restrictive_umask replacement
test_case 'L2 reads at most 286 bytes of a 64 MiB entry' oversized
printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ] || exit 1
rm -rf -- "$t"
