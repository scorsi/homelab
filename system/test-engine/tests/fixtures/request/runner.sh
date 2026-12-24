#!/bin/sh
set -eu

IFS= read -r declaration < ../in/declaration.sexp
test_name=${declaration##* :test \"}
test_name=${test_name%\"\}}

# This stand-in does not start a backend. The witness is outside RUN so that a
# cleaned run and a run that never started are distinguishable to the caller.
printf '%s\n' "$test_name" >> ../../../runner-calls
printf 'stdout of %s\000\n' "$test_name"
printf 'stderr of %s\n' "$test_name" >&2
printf 'ignored\n' > ../out/undeclared
printf 'partial report of %s\n' "$test_name" > ../out/report
printf 'environment output\n' > ../out/environment-box.stdout

case "$test_name" in
    failing)
        printf 'test-statement 1\nclass failure\nreason wrong answer\n' > ../out/statement
        exit 1 ;;
    timing)
        printf 'test-statement 1\nclass timeout\n' > ../out/statement
        exit 1 ;;
    broken)
        printf 'test-statement 1\nclass pas' > ../out/statement
        exit 0 ;;
    *)
        printf 'environment error\n' > ../out/environment-box.stderr
        printf 'test-statement 1\nclass pass\n' > ../out/statement
        exit 0 ;;
esac
