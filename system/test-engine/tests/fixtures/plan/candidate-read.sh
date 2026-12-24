#!/bin/sh
set -eu
export LC_ALL=C

if [ "$#" -ne 3 ]; then
    printf 'usage: sh %s ABSOLUTE-PLAN-TEST ABSOLUTE-TEST-ENGINE ABSOLUTE-SCRATCH\n' "$0" >&2
    exit 2
fi

executable=$1
project=$2
scratch=$3
for path in "$executable" "$project" "$scratch"; do
    case $path in
        /*) ;;
        *) printf 'not an absolute path: %s\n' "$path" >&2; exit 2 ;;
    esac
done

work=$(mktemp -d "$scratch/candidate-read.XXXXXX")
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf -- "$work"; else
    printf "FAIL P6 candidate read error precedes nonzero exit; evidence: %s\n" "$work" >&2
fi' EXIT
cd "$work"
mkdir tests
ln -s "$project/modules" modules
ln -s "$project/tests/fixtures" tests/fixtures

strace -f -qq -y -s 256 -e trace=read,wait4 -o baseline.trace \
    "$executable" --candidate-read-baseline > baseline.stdout

# Find the parent's first read of the candidate pipe after the marker. At that
# point the child has written the line and can exit with its scripted status
# without writing again. Count syscall starts, including those that resume.
ordinal=$(awk '
    $2 ~ /^read\(/ {
        count[$1]++
        descriptor[$1] = substr($2, 1, index($2, ">"))
    }
    descriptor[$1] ~ /<pipe:/ && index($0, "\"candidate read failure marker\\n\"") {
        owner = $1; pipe = descriptor[$1]; markers++; next
    }
    $1 == owner && $2 ~ /^read\(/ && descriptor[$1] == pipe && !ordinal {
        ordinal = count[$1]
    }
    END {
        if (markers != 1 || !ordinal) exit 1
        print ordinal
    }
' baseline.trace)

strace -f -qq -y -s 256 -e trace=read,wait4 -e "inject=read:error=EIO:when=$ordinal" \
    -o injected.trace "$executable" --candidate-read-error > injected.stdout
grep -Eq 'read\([^ ]*<pipe:.*EIO .*INJECTED' injected.trace
grep -Eq 'wait4\(.*WEXITSTATUS\(s\) == 12' injected.trace
cat injected.stdout
