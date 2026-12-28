#!/bin/sh
# Replay the bootstrap handoff from committed sources, retaining the evidence.
set -eu
export LC_ALL=C
unset CDPATH
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 1 ] && [ -n "$1" ] || { echo 'usage: handoff-replay.sh WORK' >&2; exit 2; }
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
work=$(realpath -m -- "$1")
case "$work/" in "$repo/"*) die 'WORK must be outside the checkout';; esac
for tool in git find diff cmp strace perl unshare mount umount flock; do
    command -v "$tool" >/dev/null || die "missing prerequisite: $tool"
done
# What the suites need of the host; none is skipped. strace and perl are for the
# replay's own observation of the builds and for the suite of the product package,
# which is in shell. That of the product build is too: it needs perl, and strace
# for an observation that it leaves out by default. The suites of the test
# product start neither: they have a tracer of their own, and need what the probe
# of strace shows, that a process may trace its children, into new namespaces.
# flock is for a test executable that they start.
[ "$(uname -m)" = x86_64 ] || die 'missing prerequisite: an x86-64 host'
# checks supervision signals a process group by a descriptor.
uname -r | awk -F '[.-]' '{exit !($1 > 6 || ($1 == 6 && $2 >= 9))}' ||
    die "missing prerequisite: Linux 6.9 or later, not $(uname -r)"
unshare -Urpfi true || die 'missing prerequisite: unprivileged user, PID and IPC namespaces'
unshare --user --map-auto --map-root-user true ||
    die 'missing prerequisite: subordinate user and group IDs, with newuidmap and newgidmap'
unshare -Urm --propagation private true ||
    die 'missing prerequisite: unprivileged private mount namespaces'
# A bind mount of a directory over itself, seen by that namespace alone.
unshare -Urm --propagation private sh -c 'mount --bind "$1" "$1" && umount "$1"' sh "$repo/bootstrap" ||
    die 'missing prerequisite: bind mounts in an unprivileged private mount namespace'
# The tracer, with the options that the replay and the suites give it: it follows
# a child into new namespaces, and fails a call of a child. The shell gives 7
# when its child failed; a tracer that refuses an option gives a status of its own.
probe_tracer() {
    strace -f -qq -yy --kill-on-exit --decode-pids=pidns -o /dev/null \
        -e trace=unshare "$@"
}
probe_tracer unshare -Urpfi true ||
    die 'missing prerequisite: strace of a child that creates namespaces'
probed=0
probe_tracer -e inject=unshare:error=EIO:when=1 sh -c 'unshare -Ur true 2>/dev/null || exit 7' || probed=$?
[ "$probed" -eq 7 ] || die 'missing prerequisite: strace that fails a call of a child'
# An unprivileged seccomp filter, which checks supervision sets to fail one read:
# a process sets one that fails getppid (110) with EIO (5), and calls it. 157 is
# prctl, 38 PR_SET_NO_NEW_PRIVS, and 22, 2 PR_SET_SECCOMP with a filter.
perl -e '
    my $filter = join "", map { pack "SCCL", @$_ }
        [0x20, 0, 0, 0], [0x15, 0, 1, 110], [0x06, 0, 0, 0x50000 | 5], [0x06, 0, 0, 0x7fff0000];
    syscall(157, 38, 1, 0, 0, 0) == 0 or exit 1;
    syscall(157, 22, 2, pack("S x6 P", 4, $filter)) == 0 or exit 1;
    exit !(syscall(110) == -1 && $! == 5);
' || die 'missing prerequisite: unprivileged seccomp filters'
# The tracer of the test product traces what it starts, under Yama too.
yama=/proc/sys/kernel/yama/ptrace_scope
if [ -e "$yama" ]; then
    case "$(cat "$yama")" in
        0|1) ;;
        *) die "missing prerequisite: a process may not trace its children (yama ptrace_scope $(cat "$yama"))";;
    esac
fi
umask 077
mkdir -p -- "$work"
t=$(mktemp -d -- "$work/handoff-replay.XXXXXXXX")
printf 'Handoff evidence: %s\n' "$t"
status() { git -C "$repo" status --porcelain --untracked-files=all; }
status > "$t/before"
test ! -s "$t/before" || die 'start with a clean checkout'
revision=$(git -C "$repo" rev-parse HEAD)
printf '%s\n' "$revision" > "$t/revision"
uname -a > "$t/platform"

start() { started=$(date +%s%N); }
pass() {
    elapsed=$(( ($(date +%s%N) - started) / 1000000 ))
    printf 'PASS %s (%s ms)\n' "$*" "$elapsed" | tee -a "$t/steps"
}
logged() {
    log=$1; shift
    if ! "$@" > "$log" 2>&1; then
        tail -n 40 "$log" >&2
        die "see $log"
    fi
}
archive_into() {
    mkdir "$1"
    tar -xf "$t/checkout.tar" -C "$1"
}

start
git -C "$repo" archive --format=tar "$revision" > "$t/checkout.tar"
ws=$t/workspace
archive_into "$ws"
pass "clean workspace from $revision"

start
"$ws/bootstrap/tests/restrict-path.sh" "$t/path"
mkdir "$t/home" "$t/tmp"
logged "$t/bootstrap.log" env -i HOME="$t/home" TMPDIR="$t/tmp" LC_ALL=C PATH="$t/path" \
    "$ws/bootstrap/tools/build.sh" "$work/bootstrap" \
    zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
engine0=$(sed -n 's/^Build engine: //p' "$t/bootstrap.log")
run=${engine0%/build-engine/hlab-build}
test "$run" != "$engine0" && test -x "$engine0" || die 'missing seed distribution'
printf 'Bootstrap run: %s\n' "$run"
test -z "$(find "$t/home" "$t/tmp" -mindepth 1 -print)" || die 'bootstrap used host HOME or TMPDIR'
pass 'engine 0 built with pinned toolchains on a restricted PATH'

config=$t/config
cat > "$config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
toolchain-root rust $run
toolchain-root ocaml $run
toolchain-root c $run
environment PATH $t/path
environment LC_ALL C
EOF
mkdir "$t/traces"
seed_workspace=$ws

object_list() (cd "$1/objects" && find . -type f -print | sort)
create_store() {
    [ ! -e "$store" ] && [ ! -e "$index" ] || die "$stage store or index already exists"
    logged "$t/$stage.store-create" "$1" store-create --store "$store" \
        --layout-version 1 --algorithm b3 --encoding none
    object_list "$store" > "$t/$stage.initial-objects"
    [ ! -s "$t/$stage.initial-objects" ] && [ ! -e "$index" ] ||
        die "$stage did not start with an empty store and absent index"
    printf '0 objects; index absent: %s\n' "$index" > "$t/$stage.initial-state"
}

build() {
    # build accepts only one --product. Request every target of the store's
    # product explicitly so the shared archive is executed only once in a cold build.
    # The warm store-product check below guards against omissions from this list.
    run_build --product build \
        content-addressed-store:archive content-addressed-store:caller content-addressed-store:lib \
        content-addressed-store:test content-addressed-store-testkit:ownership \
        content-addressed-store-testkit:tool \
        content-addressed-store:ocaml-binding content-addressed-store:ocaml-binding-test "$@"
}
expected_processes() {
    # A test run is its own process. The archive of a library with C stubs, the
    # engine's, the store's OCaml binding, the package manager's, the test
    # engine's, the process backend's or the testkit's tracing library, launches
    # ocamlopt and then the archiver, through the same launcher, in one action
    # request.
    awk '
        NR == FNR { if ($1 == "executed") label[$4] = $2; next }
        $2 == "test-run" {print "test"; next}
        $2 == "c-test-compile" {print "c"; next}
        $2 ~ /^ocaml-(depend|mli|ml|c-stub|archive|link)$/ {
            print "ocaml";
            if ($2 == "ocaml-archive" &&
                    (label[$1] == "build-engine:library" ||
                     label[$1] == "content-addressed-store:ocaml-binding" ||
                     label[$1] == "package-manager:library" ||
                     label[$1] == "test-backend-process:library" ||
                     label[$1] == "test-engine:library" ||
                     label[$1] == "test-testkit:trace-library")) print "ocaml";
            next
        }
        $2 == "test-compile" || $2 == "rlib" || $2 == "staticlib" || $2 == "bin" {
            print "rust"; next
        }
        {exit 1}
    ' "$t/$stage.report" "$t/$stage.requests" > "$t/$stage.expected-processes" ||
        die "$stage: a request of an unknown kind"
}
run_build() {
    : > "$t/traces/$stage"
    set -- env -i "$engine" build --config "$config" --workspace "$ws" --store "$store" \
        --index "$index" --scratch "$scratch" --trace "$t/traces/$stage" --out "$t/$stage.out" "$@"
    case "$stage" in
        # Some tests trace their own children, which one tracer alone may do: the
        # stage test-product, which runs them, is not traced.
        generation-1|generation-2|test-product) ;;
        *) set -- strace -f -qq -y -s 4096 --decode-pids=pidns \
            -e trace=execve,execveat,clone,clone3,fork,vfork,chdir,fchdir,link,linkat \
            -o "$t/$stage.syscalls" "$@";;
    esac
    logged "$t/$stage.report" "$@"

    # Demand complete request/result pairs and match their keys, in order, to
    # validated executions. The report supplies the label/ID for each key.
    awk '
        $1 == "request" && NF == 3 && !key {key = $2; print $2, $3; next}
        $1 == "result" && NF == 3 && key && $2 == key && $3 == "ok" {key = ""; next}
        {bad = 1}
        END {if (bad || key) exit 1}
    ' "$t/traces/$stage" > "$t/$stage.requests" || die "$stage has an invalid execution trace"
    cut -d ' ' -f 1 "$t/$stage.requests" > "$t/$stage.request-keys"
    awk '$1 == "executed" {print $4}' "$t/$stage.report" > "$t/$stage.executed-keys"
    cmp "$t/$stage.request-keys" "$t/$stage.executed-keys"
    awk '$1 == "executed" {print $2, $3}' "$t/$stage.report" | sort > "$t/$stage.executed"
    awk '$1 == "executed" || $1 == "hit" {print $2, $3}' "$t/$stage.report" | sort > "$t/$stage.actions"
    awk '$1 == "hit" {print $2, $3, $4}' "$t/$stage.report" | sort > "$t/$stage.hit-keys"
    ! grep -Eq '^(failed|skipped|rejected) ' "$t/$stage.report" || die "$stage has failed actions"
    # Of a build without a system call trace too: a request of a kind that no
    # launch is known for is refused.
    expected_processes
}

observed_processes() {
    # Count every start of a pinned launcher or of the mounted test executable
    # that succeeded, whoever makes it: the engine, a thread of it or a process
    # in between. One kind is not a launch by the engine and does not count: a
    # test, as those of the test product, that starts its own executable again.
    # What tells them apart is what the starting process runs: it, or a process
    # that it descends from, was already running the mounted test executable when
    # it was created. A test that starts a launcher does count, and so fails the
    # comparison.
    #
    # What was started is the file that the path of the call leads to, not its
    # text: a relative path is taken from the directory of the process, which the
    # trace gives from the directory of this shell on, and symbolic links are
    # followed. A call that was interrupted in the trace counts where it returns.
    #
    # A first reading collects the processes and threads that each creation made,
    # by the line where the call starts: nothing of a child comes before it. It
    # gives the child the directory of its creator, shared by CLONE_FS. Inside a
    # PID namespace the number that the tracer uses is in a comment.
    perl -MCwd=realpath -ne '
        BEGIN {
            ($run, $scratch, $start) = splice @ARGV, 0, 3;
            $reading = 1;
            %kind = ("$run/ocaml/run.sh" => "ocaml", "$run/rust/run.sh" => "rust",
                "$run/zig/c-run.sh" => "c", "$scratch/action/test" => "test");
            for (keys %kind) { my $real = realpath($_); $kind{$real} = $kind{$_} if defined $real }
        }
        sub text { my $p = shift; $p =~ s/\\(?:([0-7]{1,3})|(.))/defined($1) ? chr(oct($1)) : $2/eg; $p }
        # The absolute path without . and .., or nothing when the directory is not known.
        sub absolute {
            my ($p, $from) = @_;
            if ($p !~ m{^/}) { return undef unless defined $from; $p = "$from/$p" }
            my @parts;
            for (split m{/+}, $p) {
                if ($_ eq "..") { pop @parts } elsif ($_ ne "" && $_ ne ".") { push @parts, $_ }
            }
            return "/" . join "/", @parts;
        }
        sub started {
            my ($p) = @_;
            return $kind{$p} if exists $kind{$p};
            my $real = realpath($p);
            return defined $real ? $kind{$real} : undef;
        }
        /^(\d+) +(.*)/ or die "trace line without a process: $_";
        ($pid, $call) = ($1, $2);
        $line++;
        if ($reading == 1) {
            if ($call =~ /^(?:clone3?|v?fork)\(/) {
                ($from{$pid}, $shared{$pid}) = ($line, $call =~ /\bCLONE_FS\b/);
            }
            if ($call =~ m{^(?:<\.\.\. )?(?:clone3?|v?fork)\b.* = (\d+)(?: /\* (\d+) in strace.s PID NS \*/)?$}) {
                $child = $2 // $1;
                die "a creation returns without a start: $_" unless exists $from{$pid};
                $twice{$child} = 1 if $created{$child}++;
                push @{$births{$from{$pid}}}, [$child, $shared{$pid}];
            }
        } else {
            $directory{$pid} = \(my $first = $start) if $line == 1;
            for (@{$births{$line} // []}) {
                my ($child, $share) = @$_;
                $directory{$child} = $share ? $directory{$pid} : \(my $copy = ${$directory{$pid} // \undef});
                $test{$child} = $test{$pid};
            }
            die "process number $pid used twice in the trace\n" if $twice{$pid};
            $directory{$pid} //= \(my $unknown);
            # Join the two halves of a call that the trace interrupted.
            if ($call =~ /^((?:execve|execveat|chdir|fchdir)\(.*) <unfinished \.\.\.>$/) {
                $pending{$pid} = $1;
                $call = "";
            } elsif ($call =~ /^<\.\.\. (execve|execveat|chdir|fchdir) resumed>(.*)/) {
                my $end = $2;
                defined $pending{$pid} && $pending{$pid} =~ /^\Q$1\E\(/
                    or die "a call returns without a start: $_";
                $call = delete($pending{$pid}) . $end;
            }
            if ($call =~ / = 0$/) {
                if ($call =~ /^chdir\("((?:[^"\\]|\\.)*)"/) {
                    ${$directory{$pid}} = absolute(text($1), ${$directory{$pid}});
                } elsif ($call =~ /^fchdir\(\d+<(.*)>\) /) {
                    ${$directory{$pid}} = text($1);
                } elsif ($call =~ /^execve\("((?:[^"\\]|\\.)*)",/) {
                    $p = absolute(text($1), ${$directory{$pid}});
                } elsif ($call =~ /^execveat\((?:AT_FDCWD|\d+)<((?:[^<>\\]|\\.)*)>, "((?:[^"\\]|\\.)*)",/) {
                    $p = $2 eq "" ? text($1) : absolute(text($2), text($1));
                }
                if ($call =~ /^execve/) {
                    defined $p || $test{$pid} or die "cannot tell what this starts: $_";
                    $kind = defined $p ? started($p) : undef;
                    print "$kind\n" if defined $kind && !($kind eq "test" && $test{$pid});
                    $test{$pid} = 1 if ($kind // "") eq "test";
                    undef $p;
                }
            }
        }
        if (eof) { $reading++; $line = 0 }
    ' "$run" "$scratch" "$(pwd -P)" "$t/$stage.syscalls" "$t/$stage.syscalls" > "$t/$stage.processes" ||
        die "$stage: unreadable process trace"
    diff -u "$t/$stage.expected-processes" "$t/$stage.processes" ||
        die "$stage: the launches are not those of the requests"
    printf 'Processes observed: %s (%s requests)\n' \
        "$(wc -l < "$t/$stage.processes")" "$(wc -l < "$t/$stage.requests")"
}

# Scratch's absolute path is part of every action key and can appear in
# non-distribution artifacts. Keep that path fixed, not its contents:
# every cold execution recreates scratch/action before running.
scratch=$t/scratch
for generation in 1 2; do
    start
    stage=generation-$generation
    store=$t/S$generation index=$t/I$generation
    case "$generation" in
        1) engine=$engine0;;
        2) engine=$t/generation-1.out/build-cli/hlab-build/hlab-build;;
    esac
    create_store "$engine"
    build content-addressed-store:header
    [ -s "$t/$stage.executed" ] && [ ! -s "$t/$stage.hit-keys" ] ||
        die "$stage was not all executions"
    test -x "$t/$stage.out/build-cli/hlab-build/hlab-build"
    pass "engine $generation restored: $(wc -l < "$t/$stage.executed") executions, no hits"
done
cmp "$t/generation-1.actions" "$t/generation-2.actions"
engine1=$t/generation-1.out/build-cli/hlab-build/hlab-build
engine2=$t/generation-2.out/build-cli/hlab-build/hlab-build

inventory() (
    cd "$1"
    find . -printf '%y %P\n' | sort
)
compare_outputs() (
    left=$1 right=$2 mode=$3
    inventory "$left" > "$t/$mode.left"
    inventory "$right" > "$t/$mode.right"
    diff -u "$t/$mode.left" "$t/$mode.right"
    awk '$1 != "d" && $1 != "f" {exit 1}' "$t/$mode.left"
    files=0 normalized=0
    sed -n 's/^f //p' "$t/$mode.left" > "$t/$mode.files"
    while IFS= read -r file; do
        files=$((files + 1))
        if test -x "$left/$file"; then
            test -x "$right/$file" || die "lost executable flag: $file"
        else
            test ! -x "$right/$file" || die "unexpected executable flag: $file"
        fi
        if cmp -s "$left/$file" "$right/$file"; then
            printf 'identical %s\n' "$file"
            continue
        fi
        case "$mode:$file" in
            cold:content-addressed-store/test/stdout)
                # libtest is run with --test-threads=1; do not reorder its lines.
                pattern='^(test result: ok\. .*; finished in )[0-9]+\.[0-9]+s$'
                for side in left right; do
                    case "$side" in left) src=$left;; right) src=$right;; esac
                    test "$(grep -Ec "$pattern" "$src/$file")" -eq 1 ||
                        die "expected one libtest duration in $src/$file"
                    sed -E "s/$pattern/\\1<DURATION>/" "$src/$file" > "$t/$mode.$side.normalized"
                done
                diff -u "$t/$mode.left.normalized" "$t/$mode.right.normalized" >&2 ||
                    die "$file differs beyond the libtest duration"
                printf 'duration only %s\n' "$file"
                normalized=$((normalized + 1));;
            header-comment:content-addressed-store/header/hlab-cas.h)
                printf 'edited source export %s\n' "$file";;
            *) die "unexpected bytes: $left/$file and $right/$file";;
        esac
    done < "$t/$mode.files"
    printf '%s files compared; %s normalized\n' "$files" "$normalized"
)

start
for dir in "${engine1%/*}" "${engine2%/*}"; do
    test "$(find "$dir" -mindepth 1 -maxdepth 1 -type f -printf '%f\n' | sort)" = \
        "$(printf '%s\n' hlab-build hlab-build-real ld-linux-x86-64.so.2 libc.so.6 libm.so.6)" ||
        die "unexpected distribution files in $dir"
done
compare_outputs "$t/generation-1.out" "$t/generation-2.out" cold > "$t/cold.comparison"
grep -v '^identical ' "$t/cold.comparison"
pass 'cold restorations agree, including all five distribution files byte for byte'

# The acceptance verifier itself uses git archive HEAD. Give it a checkout of
# the pinned revision without any ignored files from the original checkout.
start
logged "$t/verification-checkout.log" git clone --quiet --shared --no-checkout -- "$repo" "$t/verifier"
logged "$t/verification-checkout.log" git -C "$t/verifier" checkout --quiet --detach "$revision"
pass 'verification checkout at the archived revision'

# The native tests of the language, by name and before any scenario: the engine,
# the package manager and the runner of the scenarios are written with it, and a
# scenario is no judge of what its runner is made of (system/test-cli/docs/
# verification.md, "What comes before the scenarios"). A store of its own makes
# each of them run here; a suite that fails is a failed action.
language_tests() {
    # Each ocaml-test of foundation/sexp-lang/build.sexp: every target but
    # library and library-modules.
    printf 'sexp-lang:%s\n' core-order eval host kernel lang-core lang-kernel lang-set lang-string \
        lang-test lang-walk modules numbers reader values
}
start
stage=language engine=$engine1
store=$t/S-language index=$t/I-language
create_store "$engine"
run_build $(language_tests)
# As in the package product below, a hit is of a test program that several
# targets compile: it reuses a key that this build has executed.
awk '$1 == "executed" {ran[$4] = 1} $1 == "hit" && !($4 in ran) {exit 1}' "$t/$stage.report" ||
    die "$stage reused a result from outside this build"
language_tests | sed 's/$/ run/' > "$t/$stage.expected-runs"
grep ' run$' "$t/$stage.executed" | diff -u "$t/$stage.expected-runs" - ||
    die "$stage did not run exactly the native tests of the language"
observed_processes
# The whole product has nothing left to execute: the list lacks no test.
stage=language-product
run_build --product sexp-lang
observed_processes
[ ! -s "$t/$stage.executed" ] || die 'a target of the language is not in the list of its tests'
pass "native tests of the language with restored engine 1: $(wc -l < "$t/language.expected-runs") targets run"

start
logged "$t/build-suite.log" "$t/verifier/system/build-cli/tests/verify.sh" "$engine1" "$run" "$t/suites"
pass 'build suite with restored engine 1 (acceptance with the engine it rebuilds)'
start
# The one check of the store that is no scenario and no action: import ignores
# the owner and the group of a file. The program, which engine 1 built in the
# second generation, starts unshare, newuidmap and newgidmap of the host, that
# the PATH of an action does not have. A host that cannot give a process a second
# owner fails here. The other tests of the store ran in both generations.
ownership=$t/ownership
mkdir "$ownership" "$ownership/work"
if (cd "$ownership/work" && env -i PATH="$PATH" LC_ALL=C \
        "$t/generation-2.out/content-addressed-store-testkit/ownership/ownership") \
        > "$ownership/stdout" 2> "$ownership/stderr" &&
    echo 'PASS import ignores owner and group' | cmp - "$ownership/stdout" >&2
then
    pass 'ownership program of the store, built by restored engine 1: import ignores owner and group'
else
    tail -n 40 "$ownership/stdout" "$ownership/stderr" >&2
    die "the ownership program of the store did not pass: see $ownership"
fi

publication_links() {
    grep -E 'link(at)?\(.*"/[^"]*/objects/' "$t/$stage.syscalls" > "$t/$stage.publications" || test "$?" -eq 1
}

# The package product, built by the restored engine 1 from an empty store of its
# own, so that the warm and edit stages below keep the store of generation 2.
# `--product package` covers every target of its projects, package-systemtest and
# package-testkit (files and the tool of its scenarios, no test), package-manager (the
# library and one target for each of its six unit suites) and package-cli
# (hlab-package). A suite that fails is a failed action.
start
stage=package engine=$engine1
store=$t/S-package index=$t/I-package
create_store "$engine"
run_build --product package
[ -s "$t/$stage.executed" ] || die "$stage executed nothing"
# Unlike a generation, this build has hits: the suites compile the same test
# support, one action key for all of them. Each hit must reuse a key that this
# build has already executed.
awk '$1 == "executed" {ran[$4] = 1} $1 == "hit" && !($4 in ran) {exit 1}' "$t/$stage.report" ||
    die "$stage reused a result from outside this build"
# The suites are the test targets of system/package-manager/build.sexp.
printf 'package-manager:%s run\n' artifact-report candidate-plan host installation native node-formats \
    > "$t/$stage.expected-runs"
grep ' run$' "$t/$stage.executed" | diff -u "$t/$stage.expected-runs" -
hlab_package=$t/$stage.out/package-cli/hlab-package/hlab-package
test -x "$hlab_package" || die 'hlab-package was not restored'
observed_processes
pass "package product built by engine 1: $(wc -l < "$t/$stage.executed") executions, $(wc -l < "$t/$stage.hit-keys") hits within the build, six unit suites run"

start
stage=package-warm
run_build --product package
observed_processes
test ! -s "$t/$stage.executed"
cmp "$t/package.actions" "$t/$stage.actions"
compare_outputs "$t/package.out" "$t/$stage.out" package-warm > "$t/$stage.comparison"
pass 'package product warm: all hits and identical restoration'

# The acceptance suite of hlab-package, from the verification checkout: like the
# other verifiers, it archives HEAD. Its system call fault matrix is never
# skipped here.
start
logged "$t/package-acceptance.log" "$t/verifier/system/package-cli/tests/acceptance/run.sh" \
    "$engine1" "$hlab_package" "$run" \
    "$t/generation-1.out/content-addressed-store-testkit/tool/cas-test-tool" "$t/suites"
pass 'package acceptance suite with restored engine 1 and hlab-package, injection matrix included'

# The test product, built by the restored engine 1 on the store and the index of
# the package stage, which hold what test-engine links. `--product test` covers
# every target of test-engine, test-runner, test-backend-process, test-cli and
# test-testkit. Two builds make it. The first, traced, requests every target but
# the untraced ones, whose tests trace their own children and cannot be traced
# themselves. The second is the product, and has those targets left to execute.
untraced_targets() {
    # The test targets of test-testkit whose sources start the engine of its
    # tracer: tests/box_test.ml and tests/tracer_test.ml.
    printf 'test-testkit:%s\n' box-units tracer-units
}
test_product() {
    # The complete product: LABEL KIND NAME for each deftarget of the five build
    # files, by label. The kind is the rule with the field that decides what it
    # exports, :distribution of a binary or :executable of a test; the name is the
    # :archive of a library, the :output of a binary, and - for a test.
    # A build that omits one, or a target that this list lacks, is a failure.
    cat <<'EOF'
test-backend-process:isolation test-restorable -
test-backend-process:library library test_backend_process
test-backend-process:relocatable-probe binary-relocatable relocatable-probe
test-cli:command binary-relocatable test-command
test-cli:runner binary-relocatable test-runner
test-engine:artifact-report test-internal -
test-engine:classification test-internal -
test-engine:library library test_engine
test-engine:passes test-restorable -
test-engine:passes-probe binary-none passes-probe
test-engine:plan test-restorable -
test-engine:projects test-restorable -
test-engine:request test-restorable -
test-engine:run-key test-internal -
test-engine:statement test-internal -
test-engine:supervision test-restorable -
test-engine:test-file test-internal -
test-engine:work test-internal -
test-runner:conformance library test_runner_conformance
test-runner:declaration test-internal -
test-runner:fake-backend library test_runner_fake_backend
test-runner:fake-conformance test-internal -
test-runner:library library test_runner
test-runner:native test-internal -
test-runner:report test-internal -
test-runner:runner test-restorable -
test-testkit:box binary-relocatable box
test-testkit:box-units test-internal -
test-testkit:checks binary-relocatable checks
test-testkit:host-units test-internal -
test-testkit:reader-units test-internal -
test-testkit:sites-units test-internal -
test-testkit:trace-library library test_trace
test-testkit:tracer binary-relocatable tracer
test-testkit:tracer-units test-internal -
test-testkit:units test-internal -
EOF
}
test_product_targets() { test_product | cut -d ' ' -f 1; }
test_product_files() {
    # What a target restores, by its kind (system/build-engine/docs/rules.md,
    # "OCaml archives, links and tests"): its directory, d, and in it regular
    # files, x if executable and f if not. A test exports its two streams, and
    # the executable test when it is restorable; a binary its one executable, or
    # the five files of a relocatable distribution; a library its two archives,
    # and the interface and the native code of its units, which are * here: one
    # of each at least, whatever their number.
    test_product | awk '
        {
            directory = $1; sub(":.*", "", directory)
            print "d", directory
            directory = $1; sub(":", "/", directory)
            print "d", directory
            directory = directory "/"
        }
        $2 ~ /^test-/ {print "f", directory "stderr"; print "f", directory "stdout"}
        $2 == "test-restorable" {print "x", directory "test"}
        $2 ~ /^binary-/ {print "x", directory $3}
        $2 == "binary-relocatable" {
            print "f", directory $3 "-real"
            print "x", directory "ld-linux-x86-64.so.2"
            print "f", directory "libc.so.6"
            print "f", directory "libm.so.6"
        }
        $2 == "library" {
            print "f", directory $3 ".a"; print "f", directory $3 ".cmxa"
            print "f", directory "*.cmi"; print "f", directory "*.cmx"; print "f", directory "*.o"
        }
    ' | sort -u
}
check_test_product_targets() {
    # What the build restored, to the type and the executable flag of each entry,
    # and what it reports on, since every target of the product has actions: those
    # of other products are the dependencies.
    test_product_files > "$t/$stage.expected-files"
    (
        cd "$t/$stage.out"
        find . -mindepth 1 \( -type f -perm -100 -printf 'x %P\n' -o -printf '%y %P\n' \)
    ) | sed -E 's,^(f [^/]*/[^/]*)/[^/]*\.(cmi|cmx|o)$,\1/*.\2,' |
        sort -u | diff -u "$t/$stage.expected-files" - ||
        die "$stage did not restore exactly the targets of the product"
    test_product_targets > "$t/$stage.expected-targets"
    awk '{print $1}' "$t/$stage.actions" | grep '^test-' | sort -u |
        diff -u "$t/$stage.expected-targets" - || die "$stage does not report on exactly the targets of the product"
}
start
stage=test-observed engine=$engine1
store=$t/S-package index=$t/I-package
run_build $(test_product_targets | grep -vxF -e "$(untraced_targets)")
[ -s "$t/$stage.executed" ] || die "$stage executed nothing"
observed_processes
stage=test-product
run_build --product test
check_test_product_targets
untraced_targets > "$t/$stage.untraced"
cut -d ' ' -f 1 "$t/$stage.executed" | sort -u | diff -u - "$t/$stage.untraced" ||
    die "$stage did not execute exactly the targets that the traced build leaves out"
# The actions of those targets, by their build file and the OCaml rule: two
# ocaml-test. The names of their sources have an underscore, so their compilations
# have their places in the order of the paths. box-units has the seven modules of
# src/box/, .ml then .mli, and tests/box_test.ml. tracer-units has
# src/tracing/tracing_process.ml and .mli, tests/tracer_test.ml, and one C stub.
{
    printf 'test-testkit:box-units %s\n' discover link run ml-0 mli-1 ml-2 mli-3 ml-4 mli-5 \
        ml-6 mli-7 ml-8 mli-9 ml-10 mli-11 ml-12 mli-13 ml-14
    printf 'test-testkit:tracer-units %s\n' discover link run ml-0 mli-1 ml-2 stub-0
} | sort > "$t/$stage.expected-untraced"
awk 'NR == FNR {untraced[$1] = 1; next} $1 in untraced' "$t/$stage.untraced" "$t/$stage.actions" |
    diff -u "$t/$stage.expected-untraced" - ||
    die "$stage reports other actions of the targets that are not traced"
# Each hit must reuse a key of the package stage or one that these two builds
# have already executed.
cat "$t/test-observed.report" "$t/$stage.report" > "$t/$stage.reports"
awk 'NR == FNR {if ($1 == "executed" || $1 == "hit") ran[$4] = 1; next}
    $1 == "executed" {ran[$4] = 1} $1 == "hit" && !($4 in ran) {exit 1}' \
    "$t/package.report" "$t/$stage.reports" ||
    die "$stage reused a result from outside these builds and the package stage"
# The suites are the test targets of the build files of the product.
test_product | awk '$2 ~ /^test-/ {print $1, "run"}' > "$t/$stage.expected-runs"
cat "$t/test-observed.executed" "$t/$stage.executed" | grep ' run$' | sort |
    diff -u "$t/$stage.expected-runs" - || die "$stage did not run exactly the unit suites of the product"
test_command=$t/$stage.out/test-cli/command/test-command
test -x "$test_command" || die 'test-command was not restored'
pass "test product built by engine 1: $(cat "$t/test-observed.executed" "$t/$stage.executed" | wc -l) executions, all traced but the $(wc -l < "$t/$stage.executed") of the targets that trace, $(wc -l < "$t/$stage.expected-runs") unit suites run"

start
stage=test-product-warm
run_build --product test
check_test_product_targets
observed_processes
test ! -s "$t/$stage.executed"
cmp "$t/test-product.actions" "$t/$stage.actions"
compare_outputs "$t/test-product.out" "$t/$stage.out" test-product-warm > "$t/$stage.comparison"
pass 'test product warm: all hits and identical restoration'

# The suites that judge the test product from outside, one step each and none
# skipped (system/test-cli/docs/verification.md, "The handoff replay").
#
# Each is a subcommand of the restored test-testkit:checks, which builds
# nothing: it is given the executables that the test-product stage restored, and
# reads data of the revision in the verification checkout. testkit_suite takes
# the name of the suite and its arguments but the last, WORK. The name gives the
# subcommand, WORK, the logs and the PASS line, and is taken once.
#
# A suite has passed when it ends with status 0 and the last line of its standard
# output is the count of the frame, with each of its cases passed and none
# failed. PASS is printed under that condition alone.
testkit_suites() {
    # Each suite of system/test-testkit/docs/checks.md, in the order of the
    # steps, with its number of cases by the section of its name: the sum of its
    # table of cases. For a matrix the cases of the sites are those of tables/,
    # by "The tables of sites": 143 for supervision; 72 for passes, each with two
    # faults; 177 for isolation, of which the 30 of export have two faults. No
    # count depends on the host: a line of ?, + or * is one case.
    cat <<'EOF'
acceptance 19
supervision 260
passes 157
small 17
runner 22
isolation 264
vectors 6
formats 12
tracer 13
labels 3
EOF
}
testkit_suite() {
    start
    suite=$1; shift
    result=$t/external/checks-$suite
    cases=$(testkit_suites | awk -v suite="$suite" '$1 == suite {print $2}')
    [ -n "$cases" ] || die "the suite $suite has no number of cases"
    [ ! -e "$result.log" ] || die "the suite $suite is run twice"
    if "$t/test-product.out/test-testkit/checks/checks" "$suite" "$@" "$external/$suite" \
            > "$result.log" 2> "$result.err" &&
        [ "$(tail -n 1 "$result.log")" = "$cases passed, 0 failed" ]
    then
        printf '%s\n' "$suite" >> "$t/external/suites"
        pass "external suite test-testkit:checks $suite: $(tail -n 1 "$result.log")"
    else
        tail -n 40 "$result.log" "$result.err" >&2
        die "the suite $suite: expected $cases passed, 0 failed; seen: $(tail -n 1 "$result.log"); see $result.log and $result.err"
    fi
}
# work/NAME is absent until the suite NAME creates it.
external=$t/external/work
mkdir "$t/external" "$external"
tracer=$t/test-product.out/test-testkit/tracer/tracer
restored_tests=$t/test-product.out/test-engine
sources=$t/verifier/system
tables=$sources/test-testkit/tables
cas_test_tool=$t/generation-1.out/content-addressed-store-testkit/tool/cas-test-tool
# The acceptance suite of the test command, with its known-bad corpus: engine 1
# and the store's test tool are of generation 1, hlab-package is of the package
# stage, the command and the tracer are of the test-product stage. The workspace
# is the extraction that they were built from, which the suite copies.
testkit_suite acceptance "$engine1" "$hlab_package" "$test_command" "$run" "$cas_test_tool" \
    "$tracer" "$ws"
# The others hold the fault matrices of the product.
testkit_suite supervision "$tracer" "$tables" "$restored_tests/supervision/test"
testkit_suite passes "$tracer" "$tables" "$restored_tests/passes-probe/passes-probe" \
    "$cas_test_tool"
testkit_suite small "$tracer" "$restored_tests/projects/test" "$restored_tests/request/test" \
    "$restored_tests/plan/test" "$sources/test-engine"
testkit_suite runner "$tracer" "$t/test-product.out/test-runner/runner/test"
# The three directories that a command must not see: the toolchains, and the
# workspace and the store that the executables were built from and in.
testkit_suite isolation "$tracer" "$tables" "$t/test-product.out/test-backend-process/isolation/test" \
    "$t/test-product.out/test-backend-process/relocatable-probe" "$run" "$ws" "$t/S-package"
testkit_suite vectors "$cas_test_tool" "$sources"
testkit_suite formats "$cas_test_tool" "$sources"
testkit_suite tracer "$tracer"
# The scenarios of the workspace, each in one of the two lists of the gate.
testkit_suite labels "$ws" "$ws/bootstrap/gate.labels" "$ws/bootstrap/on-demand.labels"
testkit_suites | cut -d ' ' -f 1 | diff -u - "$t/external/suites" ||
    die 'a suite of the test product was not run'

# The scenarios of the gate, in one request to the restored test command, on the
# store and the index of the package and test stages, with an index of passes of
# its own: each is run here. It is not started under strace: a scenario of the
# list places the tracer, and a process has one tracer. No path is hidden but
# those of the request: some scenarios build, and need the toolchains. The build
# configuration gives those of bootstrap/ the restricted PATH. The request has no
# time limit here: each scenario has its deadlines in its test file.
#
# Standard output has the lines of the engine and of the package manager, then
# one for each run, told by its label. The answer is the status, with a run of
# each label and none that is not a pass; what the runs of a scenario are is not
# stated a second time here.
ask_scenarios() {
    # NAME: the labels of bootstrap/NAME.labels, with the configurations that are
    # in $t/NAME, and a work directory, passes and an output of its own there.
    start
    request=$t/$1 labels=$ws/bootstrap/$1.labels
    mkdir "$request/work"
    if env -i "$test_command" run --config "$request/test-config" --workspace "$ws" --revision "$revision" \
            --hlab-build "$engine1" --build-config "$config" \
            --hlab-package "$hlab_package" --package-config "$request/package-manager-config" \
            --store "$t/S-package" --index "$t/I-package" --passes "$request/passes" --scratch "$scratch" \
            --trace "$t/traces/$1" --work "$request/work" --out "$request/out" \
            $(cat "$labels") > "$request/stdout" 2> "$request/stderr" &&
        awk 'NR == FNR {asked[$1] = 1; labels++; next}
            $2 in asked {if ($1 != "pass") bad = 1; else if (!($2 in passed)) {passed[$2] = 1; seen++}}
            END {exit bad || !labels || seen != labels}' "$labels" "$request/stdout"
    then
        pass "$1 scenarios: $(grep -c '^pass ' "$request/stdout") runs of the $(wc -l < "$labels") scenarios of $1.labels passed"
    else
        grep -Ev '^(executed|hit) ' "$request/stdout" | tail -n 40 >&2
        tail -n 40 "$request/stderr" >&2
        die "a scenario of $1.labels did not pass: see $request"
    fi
}
mkdir "$t/gate" "$t/hidden"
for file in test-config package-manager-config; do
    cat > "$t/gate/$file" <<EOF
$file 1
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
EOF
done
echo 'capability unprivileged-namespaces present' >> "$t/gate/test-config"
ask_scenarios gate

# What must run without the toolchains (system/test-cli/docs/gate.md, "The hidden
# request"): the same configuration with their root hidden from the commands of
# the scenarios. A scenario of this list fails where it sees them, so it is in
# on-demand.labels and not in gate.labels.
cp "$t/gate/package-manager-config" "$t/hidden/"
{ cat "$t/gate/test-config"; printf 'hidden-path %s\n' "$run"; } > "$t/hidden/test-config"
ask_scenarios hidden

start
stage=warm engine=$engine2
store=$t/S2 index=$t/I2
object_list "$store" > "$t/warm.objects-before"
build content-addressed-store:header
observed_processes
cmp "$t/generation-2.actions" "$t/warm.actions"
test ! -s "$t/warm.executed"
compare_outputs "$t/generation-2.out" "$t/warm.out" warm > "$t/warm.comparison"
object_list "$store" > "$t/warm.objects-after"
diff -u "$t/warm.objects-before" "$t/warm.objects-after"
# Object counts alone miss deduplicated writes. Catch those by tracing the
# store's publication link, including for the requested raw source export.
publication_links
test ! -s "$t/warm.publications" || die 'warm build attempted to publish an object'
pass "engine 2 warm: all hits, identical restoration, no publication attempt, $(wc -l < "$t/warm.objects-after") objects unchanged"

start
stage=warm-no-source-export
build
observed_processes
cmp "$t/warm.actions" "$t/$stage.actions"
test ! -s "$t/$stage.executed"
publication_links
test ! -s "$t/$stage.publications" || die 'warm action inputs were republished'
pass 'same warm action graph without requesting the raw header export: no publication attempts'

start
stage=store-product
run_build --product content-addressed-store
observed_processes
test ! -s "$t/$stage.executed"
compare_outputs "$t/generation-2.out/content-addressed-store" \
    "$t/$stage.out/content-addressed-store" store-product > "$t/$stage.comparison"
compare_outputs "$t/generation-2.out/content-addressed-store-testkit" \
    "$t/$stage.out/content-addressed-store-testkit" store-product-testkit > "$t/$stage-testkit.comparison"
pass 'the explicit store targets cover the complete store product'

expected_actions() {
    case "$1" in
        test-source) cat <<'EOF'
content-addressed-store:test compile
content-addressed-store:test run
EOF
            ;;
        manifest-comment) ;;
        interface) cat <<'EOF'
build-cli:hlab-build link
build-cli:hlab-build ml-arguments
build-cli:hlab-build ml-cli
build-engine:boundary link
build-engine:boundary ml-boundary
build-engine:boundary run
build-engine:host link
build-engine:host ml-0
build-engine:host run
build-engine:library archive
build-engine:library discover
build-engine:library ml-26
build-engine:library mli-27
build-engine:native link
build-engine:native ml-0
build-engine:native run
build-engine:summary link
build-engine:summary ml-0
build-rules-c:library ml-0
build-rules-c:library mli-1
build-rules-ocaml:library ml-0
build-rules-ocaml:library mli-1
build-rules-rust:library ml-0
build-rules-rust:library mli-1
EOF
            ;;
        header-comment) cat <<'EOF'
build-engine:boundary stub-0
content-addressed-store:caller compile
content-addressed-store:ocaml-binding stub-0
content-addressed-store:ocaml-binding-test stub-0
EOF
            ;;
        header-semantic) cat <<'EOF'
build-cli:hlab-build link
build-engine:boundary link
build-engine:boundary run
build-engine:boundary stub-0
build-engine:host link
build-engine:host run
build-engine:native link
build-engine:native run
build-engine:summary link
build-engine:summary run
content-addressed-store:caller compile
content-addressed-store:caller run
content-addressed-store:ocaml-binding archive
content-addressed-store:ocaml-binding stub-0
content-addressed-store:ocaml-binding-test link
content-addressed-store:ocaml-binding-test run
content-addressed-store:ocaml-binding-test stub-0
EOF
            ;;
        rust-test-convention) cat <<'EOF'
build-engine:boundary run
build-engine:host run
content-addressed-store:test compile
content-addressed-store:test run
EOF
            ;;
        ocaml-library-convention)
            # -g changes the six OCaml libraries' unit compilations and
            # archives. The CLI, four engine tests and the test of the store's
            # binding consume their native output; discovery and C stub
            # compilation do not use -g.
            # Numeric IDs are the zero-based source positions for units
            # whose names contain underscores, such as build_describe.ml{i} of
            # the engine and cas_ref.ml{i} of the store's binding.
            cat <<'EOF'
build-cli:hlab-build link
build-cli:hlab-build ml-arguments
build-cli:hlab-build ml-cli
build-engine:boundary link
build-engine:boundary ml-boundary
build-engine:boundary run
build-engine:host link
build-engine:host ml-0
build-engine:host run
build-engine:native link
build-engine:native ml-0
build-engine:native run
build-engine:summary link
build-engine:summary ml-0
build-engine:summary run
build-engine:library archive
build-engine:library ml-11
build-engine:library ml-13
build-engine:library ml-15
build-engine:library ml-16
build-engine:library ml-18
build-engine:library ml-2
build-engine:library ml-26
build-engine:library ml-43
build-engine:library ml-6
build-engine:library ml-7
build-engine:library ml-9
build-engine:library ml-action
build-engine:library ml-artifact
build-engine:library ml-common
build-engine:library ml-config
build-engine:library ml-declaration
build-engine:library ml-discovery
build-engine:library ml-execution
build-engine:library ml-formats
build-engine:library ml-glob
build-engine:library ml-graph
build-engine:library ml-index
build-engine:library ml-inputs
build-engine:library ml-lexical
build-engine:library ml-plan
build-engine:library ml-platform
build-engine:library ml-rule
build-engine:library ml-scratch
build-engine:library ml-summary
build-engine:library ml-toolchain
build-engine:library ml-watch
build-engine:library ml-workspace
build-engine:library mli-10
build-engine:library mli-12
build-engine:library mli-14
build-engine:library mli-17
build-engine:library mli-27
build-engine:library mli-3
build-engine:library mli-8
build-engine:library mli-action
build-engine:library mli-artifact
build-engine:library mli-declaration
build-engine:library mli-execution
build-engine:library mli-index
build-engine:library mli-rule
build-engine:library mli-summary
build-rules-c:library archive
build-rules-c:library ml-0
build-rules-c:library mli-1
build-rules-ocaml:library archive
build-rules-ocaml:library ml-0
build-rules-ocaml:library mli-1
build-rules-rust:library archive
build-rules-rust:library ml-0
build-rules-rust:library mli-1
content-addressed-store:ocaml-binding archive
content-addressed-store:ocaml-binding ml-0
content-addressed-store:ocaml-binding ml-2
content-addressed-store:ocaml-binding ml-store
content-addressed-store:ocaml-binding mli-1
content-addressed-store:ocaml-binding mli-3
content-addressed-store:ocaml-binding mli-store
content-addressed-store:ocaml-binding-test link
content-addressed-store:ocaml-binding-test ml-binding
content-addressed-store:ocaml-binding-test run
sexp-lang:library archive
sexp-lang:library ml-0
sexp-lang:library ml-10
sexp-lang:library ml-12
sexp-lang:library ml-14
sexp-lang:library ml-16
sexp-lang:library ml-2
sexp-lang:library ml-4
sexp-lang:library ml-6
sexp-lang:library ml-8
sexp-lang:library mli-1
sexp-lang:library mli-11
sexp-lang:library mli-13
sexp-lang:library mli-15
sexp-lang:library mli-17
sexp-lang:library mli-3
sexp-lang:library mli-5
sexp-lang:library mli-7
sexp-lang:library mli-9
EOF
            ;;
    esac
}

affected_test_product() {
    # test-engine:library is built from library-fields and links the store's
    # binding, and every other target of the product links it, directly or
    # through a library that does: every target is affected but those of
    # test-testkit, which link that project alone and take compile-flags.
    test_product_targets | grep -v '^test-testkit:' | sed 's/^/affected /'
}

expected_convention_changes() {
    case "$1" in
        rust-test-convention) cat <<'EOF'
declared content-addressed-store:test
affected build-engine:boundary
affected build-engine:host
affected content-addressed-store:test
EOF
            ;;
        ocaml-library-convention)
            # One require reaches build.ocaml/library-fields: build-engine, the
            # store's binding, the package manager, the test engine and the
            # process backend use it directly, while sexp-lang, the rule backends
            # and the three libraries of test-runner use it through
            # pure-library-fields in that same module.
            # The package and test products and the sexp-lang tests are outside
            # --product build but in the full graph, their test targets included.
            # The programs of build-testkit take compile-flags and link nothing.
            cat <<'EOF'
declared build-engine:library
declared build-rules-c:library
declared build-rules-ocaml:library
declared build-rules-rust:library
declared content-addressed-store:ocaml-binding
declared package-manager:library
declared sexp-lang:library
declared test-backend-process:library
declared test-engine:library
declared test-runner:conformance
declared test-runner:fake-backend
declared test-runner:library
affected build-cli:hlab-build
affected build-engine:boundary
affected build-engine:host
affected build-engine:library
affected build-engine:native
affected build-engine:summary
affected build-rules-c:library
affected build-rules-ocaml:library
affected build-rules-rust:library
affected content-addressed-store:ocaml-binding
affected content-addressed-store:ocaml-binding-test
affected package-cli:hlab-package
affected package-manager:artifact-report
affected package-manager:candidate-plan
affected package-manager:host
affected package-manager:installation
affected package-manager:library
affected package-manager:native
affected package-manager:node-formats
affected sexp-lang:core-order
affected sexp-lang:eval
affected sexp-lang:host
affected sexp-lang:kernel
affected sexp-lang:lang-core
affected sexp-lang:lang-kernel
affected sexp-lang:lang-set
affected sexp-lang:lang-string
affected sexp-lang:lang-test
affected sexp-lang:lang-walk
affected sexp-lang:library
affected sexp-lang:modules
affected sexp-lang:numbers
affected sexp-lang:reader
affected sexp-lang:values
EOF
            affected_test_product
            ;;
    esac
}

expected_historical_affected() {
    case "$1" in
        test-source) printf '%s\n' 'affected content-addressed-store:test' ;;
        manifest-comment) ;;
        interface|header-comment|header-semantic)
            # files_rules.mli is a source of the engine library. Its consumers
            # are the three backends, the CLI and the four engine tests.
            cat <<'EOF'
affected build-cli:hlab-build
affected build-engine:boundary
affected build-engine:host
affected build-engine:library
affected build-engine:native
affected build-engine:summary
affected build-rules-c:library
affected build-rules-ocaml:library
affected build-rules-rust:library
EOF
            # Both header edits change the raw export's bytes. The engine
            # library and boundary already occur above; the other consumers are
            # the OCaml binding, whose stubs include the header, with its test, the
            # package manager's library and tests and the executable of its command
            # line, which link the binding, the test product, whose engine links it,
            # and the C caller. The Rust archive does not consume the header.
            if [ "$1" != interface ]; then
                printf '%s\n' 'affected content-addressed-store:caller' 'affected content-addressed-store:header' \
                    'affected content-addressed-store:ocaml-binding' \
                    'affected content-addressed-store:ocaml-binding-test' 'affected package-cli:hlab-package' \
                    'affected package-manager:artifact-report' 'affected package-manager:candidate-plan' \
                    'affected package-manager:host' 'affected package-manager:installation' \
                    'affected package-manager:library' 'affected package-manager:native' \
                    'affected package-manager:node-formats'
                affected_test_product
            fi
            ;;
    esac
}

stub_outputs() (
    # Read the refs of the three internal stub objects from their single-output
    # index entries (format in system/build-engine/docs/formats.md).
    report=$1 entry_root=$2
    awk '$2 ~ /^(build-engine:(boundary|library)|content-addressed-store:ocaml-binding)$/ && $3 ~ /^stub-/ {print $2, $3, $4}' "$report" | sort |
        while read -r label action key; do
            ref=$(perl -e '
                use strict; use warnings;
                binmode STDIN;
                my $entry = do { local $/; <STDIN> };
                my ($magic, $key, $count, $n) = unpack("a6 H64 V V", $entry);
                die "invalid stub index entry" unless $magic eq "HBLD\x04\x01" && $key eq $ARGV[0]
                    && $count == 1 && length($entry) == 121 + $n;
                my ($name, $exec, $kind, $size, $algo, $id) =
                    unpack("x46 a$n C C Q< C H64", $entry);
                die "not a stub object" unless $name =~ /^c-stub-.*\.o$/ && !$exec && $kind == 1 && $algo == 1;
                print "$name blob,$size,b3:$id";
            ' "$key" < "$entry_root/entries/$(printf '%.2s' "$key")/$key")
            printf '%s %s %s\n' "$label" "$action" "$ref"
        done
)

# The edits request what the generations do, `--product build` and the store's
# targets, and not the package and test products. Which of their targets an edit
# affects is checked by the `affected` lists, which cover the whole graph; the
# products themselves are built and tested above.
awk '$1 == "executed" {print $2, $3, $4}' "$t/generation-2.report" | sort > "$t/baseline.keys"
stub_outputs "$t/generation-2.report" "$t/I2" > "$t/baseline.stubs"
test "$(wc -l < "$t/baseline.stubs")" -eq 3
"$engine" summarize --config "$config" --workspace "$seed_workspace" --emit "$t/base.summary"
for stage in test-source manifest-comment interface header-comment header-semantic \
    rust-test-convention ocaml-library-convention; do
    start
    mkdir "$t/$stage"
    ws=$t/$stage/workspace
    archive_into "$ws"
    store=$t/$stage/store index=$t/$stage/index
    cp -a --reflink=auto "$t/S2" "$store"
    cp -a --reflink=auto "$t/I2" "$index"
    header=foundation/content-addressed-store/include/hlab-cas.h
    case "$stage" in
        test-source)
            changed=foundation/content-addressed-store/tests/unit.rs
            sed -i 's/let expected = hash(\&data);/let expected = std::hint::black_box(hash(\&data));/' "$ws/$changed";;
        manifest-comment)
            changed=system/build-rules-c/build.sexp
            printf '\n; Handoff replay: no declaration changes.\n' >> "$ws/$changed";;
        interface)
            # Expose an already implemented value, so only the MLI is edited.
            changed=system/build-engine/src/files_rules.mli
            printf '\nval schemas : Declaration.schema list\n' >> "$ws/$changed";;
        header-comment)
            changed=$header
            printf '\n/* Handoff replay: unchanged C semantics. */\n' >> "$ws/$changed";;
        header-semantic)
            changed=$header
            # Force generated code to perform a volatile read while retaining
            # the version that the Rust library and the tests require.
            sed -i 's/^#define HLAB_CAS_ABI_VERSION 5u$/#define HLAB_CAS_ABI_VERSION ((const volatile uint32_t){5u})/' \
                "$ws/$changed";;
        rust-test-convention)
            changed=system/build-rules-rust/modules/rust.sexp
            sed -i 's/(assoc crate-fields :optimize "0" :flags \[\])/(assoc crate-fields :optimize "1" :flags [])/' \
                "$ws/$changed"
            cp "$ws/$changed" "$ws/system/build-engine/tests/repository-inputs/$changed";;
        ocaml-library-convention)
            # Change only library-fields; programs still use compile-flags.
            # Refresh the test copy of the module that defines library-fields.
            changed=system/build-rules-ocaml/modules/ocaml.sexp
            sed -i '/^  {:srcs src-modules$/ {n;s/:flags compile-flags/:flags ["-g"]/;}' "$ws/$changed"
            cp "$ws/$changed" "$ws/system/build-engine/tests/repository-inputs/$changed";;
    esac
    ! cmp -s "$seed_workspace/$changed" "$ws/$changed" || die "$stage did not change $changed"
    expected_actions "$stage" | sort > "$t/$stage.expected"
    "$engine" summarize --config "$config" --workspace "$ws" --emit "$t/$stage.summary"
    "$engine" affected --config "$config" --base "$seed_workspace" --head "$ws" > "$t/$stage.workspace-affected"
    env -i "$engine" affected --base-summary "$t/base.summary" --head-summary "$t/$stage.summary" \
        > "$t/$stage.summary-affected"
    diff -u "$t/$stage.workspace-affected" "$t/$stage.summary-affected"
    case "$stage" in
        *-convention)
            expected_convention_changes "$stage" > "$t/$stage.expected-changes"
            perl "$t/verifier/system/build-cli/tests/acceptance/decode-summary.pl" \
                "$t/base.summary" "$t/$stage.summary" > "$t/$stage.decoded"
            {
                sed -n '/^declared /p' "$t/$stage.decoded"
                cat "$t/$stage.workspace-affected"
            } > "$t/$stage.changes"
            diff -u "$t/$stage.expected-changes" "$t/$stage.changes"
            ;;
        *)
            expected_historical_affected "$stage" > "$t/$stage.expected-affected"
            diff -u "$t/$stage.expected-affected" "$t/$stage.workspace-affected"
            ;;
    esac
    build content-addressed-store:header
    for kind in expected executed; do
        printf '%s %s (%s):\n' "$stage" "$kind" "$(wc -l < "$t/$stage.$kind")"
        sed 's/^/  /' "$t/$stage.$kind"
    done
    diff -u "$t/$stage.expected" "$t/$stage.executed"
    observed_processes
    cmp "$t/generation-2.actions" "$t/$stage.actions"
    test -z "$(comm -23 "$t/$stage.hit-keys" "$t/baseline.keys")" || die "$stage used unexpected hit keys"
    case "$stage" in
        interface)
            name=build-engine/library/files_rules.cmi
            ! cmp -s "$t/generation-2.out/$name" "$t/$stage.out/$name" || die 'interface output did not change';;
        header-comment)
            stub_outputs "$t/$stage.report" "$index" > "$t/$stage.stubs"
            diff -u "$t/baseline.stubs" "$t/$stage.stubs"
            compare_outputs "$t/generation-2.out" "$t/$stage.out" header-comment > "$t/$stage.comparison"
            echo 'All three stub object refs unchanged; archive and native links hit';;
        header-semantic)
            stub_outputs "$t/$stage.report" "$index" > "$t/$stage.stubs"
            for name in c-stub-ownership.o c-stub-platform_stubs.o; do
                grep " $name " "$t/baseline.stubs" > "$t/baseline.$name"
                grep " $name " "$t/$stage.stubs" > "$t/$stage.$name"
                cmp "$t/baseline.$name" "$t/$stage.$name"
            done
            ! cmp -s "$t/baseline.stubs" "$t/$stage.stubs" || die 'store stub ref did not change'
            echo 'Store stub ref changed; the other two stub refs stayed unchanged';;
    esac
    pass "$stage invalidation matches the expected subgraph; summary and workspace comparisons agree"
done

status > "$t/after"
cmp "$t/before" "$t/after"
test "$(git -C "$repo" rev-parse HEAD)" = "$revision" || die 'HEAD changed during the replay'
echo 'PASS handoff replay: three generations, restored suites, package and test products with their suites, warm verification and seven edit variants' |
    tee -a "$t/steps"
