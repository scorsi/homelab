#!/bin/sh
set -eu
LC_ALL=C
export LC_ALL

if [ "$#" != 2 ]; then
    echo "usage: $0 ABSOLUTE-PROJECTS-EXECUTABLE ABSOLUTE-SCRATCH-DIRECTORY" >&2
    exit 2
fi
case "$1" in /*) ;; *) echo "the projects executable path must be absolute" >&2; exit 2 ;; esac
case "$2" in /*) ;; *) echo "the scratch path must be absolute" >&2; exit 2 ;; esac
if [ ! -x "$1" ] || [ ! -d "$2" ]; then
    echo "the projects executable and scratch directory must exist" >&2
    exit 2
fi

exe=$1
work=$(mktemp -d "$2/project-io.XXXXXXXX")
trap 'status=$?; if [ "$status" = 0 ]; then rm -r -- "$work"; else echo "evidence: $work" >&2; fi' EXIT
root=$work/workspace
lexicon=$root/foundation/lexicon
kit=$root/system/kit
mkdir -p "$lexicon/modules" "$kit"
printf '%s\n' '(ns build {:project "lexicon" :product "sexp-lang"})' > "$lexicon/build.sexp"
printf '%s\n' '(ns sexp-lang.core {:sexp-lang/core false})' > "$lexicon/modules/core.sexp"
printf '%s\n' '(ns build {:project "kit" :product "kit"})' > "$kit/build.sexp"
printf '%s\n' '(ns test)' > "$kit/test.sexp"
touch "$kit/listed-entry"

trace_calls=read,pread64,newfstatat,getdents64,open,openat,openat2
control() {
    strace -y -v -s 1024 -e "trace=$trace_calls" -o "$work/$1.trace" \
        "$exe" --trace-workspace "$1" "$root" > "$work/$1.stdout"
}
control index
printf '%s\n' 'index accepted: lexicon, kit' > "$work/index.expected"
cmp "$work/index.expected" "$work/index.stdout"
control test-file
printf '%s\n' 'test file accepted' > "$work/test-file.expected"
cmp "$work/test-file.expected" "$work/test-file.stdout"

# strace uses per-syscall occurrence numbers. Derive them from an undisturbed
# trace, matching the entry or the path printed beside the descriptor.
site() {
    perl -e '
        use strict;
        use warnings;
        my ($kind, $path, $observed, $trace) = @ARGV;
        open my $log, "<", $trace or die "$trace: $!";
        my ($parent, $leaf) = $path =~ m{(.*)/([^/]+)$};
        my (%calls, $batch);
        while (my $line = <$log>) {
            my ($call) = $line =~ /^(\w+)\(/ or next;
            my $n = ++$calls{$call};
            my $match;
            if ($kind eq "read") {
                $match = $call =~ /^(?:read|pread64)$/ && $line =~ /^\w+\(\d+<\Q$path\E>,/;
            } elsif ($kind eq "entry") {
                $match = $call eq "newfstatat" &&
                    ($line =~ /^newfstatat\([^,]+, "\Q$path\E",/ ||
                     $line =~ /^newfstatat\(\d+<\Q$parent\E>, "\Q$leaf\E",/);
            } elsif ($kind eq "directory-open") {
                $match = $line =~ /^open(?:at2?)?\((?:[^,]+, )?"\Q$path\E",.*\bO_DIRECTORY\b/;
            } elsif ($call eq "getdents64" && $line =~ /^getdents64\(\d+<\Q$path\E>,/) {
                $match = $kind eq "first-batch" || $batch;
                # The late fault must discard a build.sexp the kernel already listed.
                $batch ||= $line =~ /d_name="build\.sexp".* = [1-9]\d*$/;
            }
            next unless $match;
            if ($observed ne "") {
                die "injection did not land on $call for $path\n" unless index($line, $observed) >= 0;
            }
            print "$call:$n\n";
            exit 0;
        }
        die "could not locate $kind for $path in $trace\n";
    ' "$@"
}

passed=0
failed=0
inject() {
    name=$1 subject=$2 kind=$3 path=$4 action=$5 marker=$6 expected=$7
    selected=$(site "$kind" "$path" "" "$work/$subject.trace")
    call=${selected%:*} occurrence=${selected#*:}
    strace -y -v -s 1024 -e "trace=$trace_calls" \
        -e "inject=$call:$action:when=$occurrence" -o "$work/$name.trace" \
        "$exe" --trace-workspace "$subject" "$root" > "$work/$name.stdout"
    observed=$(site "$kind" "$path" "$marker" "$work/$name.trace")
    test "$selected" = "$observed"
    printf '%s\n' "$expected" > "$work/$name.expected"
    if diff -u "$work/$name.expected" "$work/$name.stdout"; then
        printf 'PASS %s\n' "$name"
        passed=$((passed + 1))
    else
        printf 'FAIL %s\n' "$name" >&2
        failed=$((failed + 1))
    fi
}

inject listed-entry-disappears index entry "$kit/listed-entry" error=ENOENT "(INJECTED)" \
    'index accepted: lexicon, kit'
inject listed-build-file-disappears index entry "$kit/build.sexp" error=ENOENT "(INJECTED)" \
    "error index $kit/build.sexp: No such file or directory"
inject directory-disappears-before-open index directory-open "$kit" error=ENOENT "(INJECTED)" \
    'index accepted: lexicon'
inject root-disappears-before-lookup index entry "$root" error=ENOENT "(INJECTED)" \
    "error index $root is not a directory"
inject directory-disappears-on-first-read index first-batch "$kit" error=ENOENT "(INJECTED)" \
    'index accepted: lexicon'
inject directory-disappears-after-batch index batch "$kit" error=ENOENT "(INJECTED)" \
    'index accepted: lexicon'
inject root-disappears-during-read index first-batch "$root" error=ENOENT "(INJECTED)" \
    "error index $root: No such file or directory"
inject directory-read-error-after-batch index batch "$kit" error=EIO "(INJECTED)" \
    "error index $kit: Input/output error"
# The control demonstrates a 500 ms evaluation budget is sufficient without
# injection. A 1500 ms delay makes the read alone exceed that budget.
inject test-file-read-counts-toward-time-limit test-file read "$kit/test.sexp" delay_enter=1500ms "(DELAYED)" \
    "error evaluation-time-limit $kit/test.sexp: evaluation exceeded its time limit"
printf '%s passed, %s failed\n' "$passed" "$failed"
test "$failed" = 0
