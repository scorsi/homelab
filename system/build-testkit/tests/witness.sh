#!/bin/sh
# Keep the exec trace for a bundle missing libm.so.6: scenarios see status and
# streams, but cannot tell whether the launcher started another program.
# build-systemtest:distribution and build-systemtest:witness-starts (test
# witness-starts) cover the other checks of a restored build-testkit:witness.
set -eu
export LC_ALL=C
unset LD_AUDIT LD_DEBUG LD_DEBUG_OUTPUT LD_LIBRARY_PATH LD_PRELOAD

[ "$#" -eq 2 ] && [ -n "$1" ] && [ -n "$2" ] || {
    echo 'usage: witness.sh DIR WORK' >&2
    exit 2
}

CDPATH=
dir=$(cd -P -- "$1" && pwd -P)
case "$2" in /*) work=$2 ;; *) work=./$2 ;; esac
umask 077
mkdir "$work"
printf 'Evidence: %s\n' "$work"
cd -P -- "$work"
work=$(pwd -P)

moved='moved bundle :;'
launcher="$moved/witness"
mkdir "$moved"
for file in ld-linux-x86-64.so.2 libc.so.6 witness witness-real; do
    cp -p "$dir/$file" "$moved/"
done

strace -f -qq -e trace=execve,execveat -o missing.trace \
    "$launcher" < /dev/null > missing.out 2> missing.err || :

# Only the launcher's exec is expected, even if a wrongly started program
# would emit nothing or have its output suppressed. Ignore the PID and env pointer.
cat > missing.exec.expected <<'EOF'
execve("moved bundle :;/witness", ["moved bundle :;/witness"], ENV) = 0
EOF
sed 's/^[[:digit:]]*[[:blank:]]*//; s/, 0x[[:xdigit:]]* \/\* [[:digit:]]* vars \*\//, ENV/' \
    missing.trace > missing.exec.actual
if ! cmp -s missing.exec.expected missing.exec.actual; then
    printf 'FAIL missing libm never starts the program\n0 passed, 1 failed\n'
    exit 1
fi

cd /
rm -rf "$work"
printf 'PASS missing libm never starts the program\n1 passed, 0 failed\n'
