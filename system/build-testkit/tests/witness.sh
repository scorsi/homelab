#!/bin/sh
# Check a restored build-testkit:witness; see ../README.md.
set -eu
export LC_ALL=C
unset LD_AUDIT LD_DEBUG LD_DEBUG_OUTPUT LD_LIBRARY_PATH LD_PRELOAD

[ "$#" -eq 2 ] && [ -n "$1" ] && [ -n "$2" ] || {
    echo 'usage: witness.sh DIR WORK' >&2
    exit 2
}

passed=0
failed=0
pass() { printf 'PASS %s\n' "$1"; passed=$((passed + 1)); }
fail() { printf 'FAIL %s\n' "$1"; failed=$((failed + 1)); }
check() {
    description=$1
    shift
    if "$@"; then pass "$description"; else fail "$description"; fi
}
finish() {
    trap - 0
    printf '%s passed, %s failed\n' "$passed" "$failed"
    [ "$failed" -eq 0 ] || exit 1
}

CDPATH=
if ! dir=$(cd -P -- "$1" && pwd -P); then
    fail 'open restored target directory'
    finish
fi
case "$2" in /*) work=$2 ;; *) work=./$2 ;; esac
umask 077
if ! mkdir "$work"; then
    fail 'create fresh WORK'
    finish
fi
printf 'Evidence: %s\n' "$work"
trap 'status=$?
    fail "test setup or evidence collection (status $status)"
    finish' 0
cd -P -- "$work"
work=$(pwd -P)

cat > files.expected <<'EOF'
ld-linux-x86-64.so.2
libc.so.6
libm.so.6
witness
witness-real
EOF
find "$dir/." ! -name . -prune -exec sh -c '
    for path do printf "%s\n" "${path##*/}"; done
' sh {} + > files.unsorted
sort files.unsorted > files.actual
check 'restored directory contains exactly the five siblings' cmp -s files.expected files.actual

regular_file() { [ -f "$1" ] && [ ! -L "$1" ]; }
not_executable() { [ ! -x "$1" ]; }
while IFS= read -r file; do
    check "$file is a regular file" regular_file "$dir/$file"
    case "$file" in
        witness|ld-linux-x86-64.so.2)
            check "$file is executable" test -x "$dir/$file" ;;
        *)
            check "$file is not executable" not_executable "$dir/$file" ;;
    esac
done < files.expected
[ "$failed" -eq 0 ] || finish
printf '/bin/sh\n' > interpreter.expected
sed -n '1{s/^#![[:blank:]]*\([^[:blank:]]*\).*$/\1/p;q;}' "$dir/witness" > interpreter.actual
check 'witness is a script of /bin/sh' cmp -s interpreter.expected interpreter.actual

relative='moved bundle :;/witness'
moved="$work/moved bundle :;"
absolute="$moved/witness"
mkdir "$moved"
while IFS= read -r file; do cp -p "$dir/$file" "$moved/$file"; done < files.expected

: > empty
printf 'unread standard input\n' > stdin.expected
line_feed='line
feed'
high_byte=$(printf '\200')
run_case() {
    name=$1
    launcher=$2
    argument_lines=$3
    shift 3
    {
        printf 'argv0: %s\n' "$launcher"
        if [ -n "$argument_lines" ]; then printf '%s\n' "$argument_lines"; fi
    } > "$name.expected"
    status=0
    # Open stdin once so the witness and cat share the same file offset.
    {
        "$launcher" "$@" > "$name.out" 2> "$name.err" || status=$?
        cat > "$name.stdin.remaining"
    } < stdin.expected
    check "$name exits with status 0" test "$status" -eq 0
    check "$name prints the exact argv" cmp -s "$name.expected" "$name.out"
    check "$name leaves stderr empty" cmp -s empty "$name.err"
    check "$name leaves stdin unread" cmp -s stdin.expected "$name.stdin.remaining"
}

for form in absolute relative; do
    case "$form" in absolute) launcher=$absolute ;; relative) launcher=$relative ;; esac
    run_case "$form no arguments" "$launcher" ''
    run_case "$form empty argument" "$launcher" 'argument 1: ""' ''
    run_case "$form spaces" "$launcher" 'argument 1: "two words"' 'two words'
    run_case "$form line feed" "$launcher" 'argument 1: "line\nfeed"' "$line_feed"
    run_case "$form double quote" "$launcher" 'argument 1: "\""' '"'
    run_case "$form high byte" "$launcher" 'argument 1: "\128"' "$high_byte"
    run_case "$form six arguments" "$launcher" \
        'argument 1: ""
argument 2: "two words"
argument 3: "line\nfeed"
argument 4: "\""
argument 5: "\128"
argument 6: "last"' \
        '' 'two words' "$line_feed" '"' "$high_byte" 'last'

    debug="$form loader"
    printf 'argv0: %s\nargument 1: "two words"\nargument 2: ""\n' "$launcher" > "$debug.expected"
    status=0
    LD_DEBUG=libs "$launcher" 'two words' '' < /dev/null > "$debug.out" 2> "$debug.err" || status=$?
    check "$debug exits with status 0" test "$status" -eq 0
    check "$debug prints the exact argv in order" cmp -s "$debug.expected" "$debug.out"

    # The shell and the loader can share a PID after exec. The shell's
    # "transferring control:" record ends its own initialization.
    # Keep every libc/libm init in a group that mentions either bundled library.
    printf 'calling init: %s/libc.so.6\ncalling init: %s/libm.so.6\n' "$moved" "$moved" > "$debug.inits.expected"
    BUNDLE="$moved" DOT_BUNDLE="$work/./moved bundle :;" awk '
        $1 ~ /^[0-9]+:$/ && $2 == "calling" && $3 == "init:" {
            path = $0
            sub(/^[[:space:]]*[0-9]+:[[:space:]]+calling init: /, "", path)
            if (path !~ /(^|\/)lib[cm]\.so\.6$/) next
            if (path == ENVIRON["DOT_BUNDLE"] "/libc.so.6") path = ENVIRON["BUNDLE"] "/libc.so.6"
            if (path == ENVIRON["DOT_BUNDLE"] "/libm.so.6") path = ENVIRON["BUNDLE"] "/libm.so.6"
            if (path == ENVIRON["BUNDLE"] "/libc.so.6" || path == ENVIRON["BUNDLE"] "/libm.so.6")
                bundled[$1] = 1
            records[$1] = records[$1] "calling init: " path "\n"
        }
        $1 ~ /^[0-9]+:$/ && $2 == "transferring" && $3 == "control:" {
            if (bundled[$1]) printf "%s", records[$1]
            delete records[$1]
            delete bundled[$1]
        }
        END {
            for (pid in bundled) printf "%s", records[pid]
        }
    ' "$debug.err" > "$debug.inits.unsorted"
    sort "$debug.inits.unsorted" > "$debug.inits.actual"
    check "$debug initializes exactly the bundled libc and libm" \
        cmp -s "$debug.inits.expected" "$debug.inits.actual"
done

mv "$moved/libm.so.6" libm.removed
printf '%s: missing distribution file: libm.so.6\n' "$relative" > missing.expected
status=0
strace -f -qq -e trace=execve,execveat -o missing.trace \
    "$relative" < /dev/null > missing.out 2> missing.err || status=$?
check 'missing libm exits with status 1' test "$status" -eq 1
check 'missing libm leaves stdout empty' cmp -s empty missing.out
check 'missing libm prints exactly the launcher diagnostic' cmp -s missing.expected missing.err

# Only the launcher's exec is expected, even if a wrongly started program
# would emit nothing or have its output suppressed. Ignore the PID and env pointer.
cat > missing.exec.expected <<'EOF'
execve("moved bundle :;/witness", ["moved bundle :;/witness"], ENV) = 0
EOF
sed 's/^[[:digit:]]*[[:blank:]]*//; s/, 0x[[:xdigit:]]* \/\* [[:digit:]]* vars \*\//, ENV/' \
    missing.trace > missing.exec.actual
check 'missing libm never starts the program' cmp -s missing.exec.expected missing.exec.actual

if [ "$failed" -eq 0 ]; then
    cd /
    rm -rf "$work"
fi
finish
