#!/bin/sh
# Usage: run.sh HLAB-BUILD HLAB-PACKAGE TEST-COMMAND TOOLCHAINS CAS-TEST-TOOL WORK [CASE...]
set -eu
export LC_ALL=C
umask 022

usage() { sed -n '2s/^# //p' "$0" >&2; exit 2; }
die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$#" -ge 6 ] || usage
for arg in "$1" "$2" "$3" "$4" "$5" "$6"; do
    case "$arg" in /*) ;; *) usage ;; esac
done
engine=$(realpath -e -- "$1")
package=$(realpath -e -- "$2")
command=$(realpath -e -- "$3")
toolchains=$(realpath -e -- "$4")
cas=$(realpath -e -- "$5")
work=$(realpath -m -- "$6")
shift 6
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd -P)
for executable in "$engine" "$package" "$command" "$cas"; do
    test -x "$executable" || die "not executable: $executable"
done
test -d "$toolchains"
case "$work" in
    /|"$repo"|"$repo/"*|"$toolchains"|"$toolchains/"*) die 'WORK must be outside the checkout and toolchains, and cannot be /' ;;
esac
for tool in perl strace timeout flock; do
    command -v "$tool" >/dev/null || die "$tool is required"
done
strace=$(command -v strace)
perl=$(command -v perl)
all='usage config overlaps work-directory signals planning effects installed-evaluates ordered-steps fresh-environments build-systemtest capability corpus cleanup host-paths materialization output-copy reuse distribution'
if [ "$#" -eq 0 ]; then
    # The names above are shell words with no wildcards.
    set -- $all
fi
selected=
for selection do
    case "$selection" in ''|*[!a-z-]*) usage ;; esac
    case " $all " in *" $selection "*) ;; *) usage ;; esac
    case " $selected " in *" $selection "*) usage ;; esac
    selected="$selected $selection"
done

mkdir -p "$work"
suite=$(mktemp -d "$work/test-acceptance.XXXXXXXX")
revision=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" archive "$revision" > "$suite/workspace.tar"
"$repo/bootstrap/tests/restrict-path.sh" "$suite/build-path"
"$cas" create "$suite/store" 1 b3 none

observe() { perl "$here/observe.pl" "$@"; }
setup() {
    c=$suite/$1
    ws=$c/workspace
    private=$c/work
    work_path=$private
    project=$ws/system/corpus-systemtest
    store=$suite/store
    index=$suite/index
    scratch=$suite/scratch
    passes=$c/passes
    configuration=$c/test-config
    builder=$engine
    packager=$package
    traced=no
    inherited=
    request_timeout_ms=110000
    omit=
    replace_option=
    replace_value=
    mkdir -p "$ws" "$private" "$c/traces" "$c/syscalls" "$scratch"
    tar -xf "$suite/workspace.tar" -C "$ws"
    cp -R "$here/fixtures/corpus-systemtest" "$project"
    mv "$project/build.fixture" "$project/build.sexp"
    mv "$project/test.fixture" "$project/test.sexp"
    mv "$project/package.fixture" "$project/package.sexp"
    # Some builders measure the environment. Keep it identical for all cases.
    cat > "$c/build-config" <<EOF
build-engine-config 3
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
toolchain-root c $toolchains
toolchain-root ocaml $toolchains
toolchain-root rust $toolchains
environment PATH $suite/build-path
environment LC_ALL C
EOF
    cat > "$c/package-config" <<'EOF'
package-manager-config 1
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
EOF
    cat > "$configuration" <<EOF
test-config 1
eval-time-limit-ms 60000
eval-memory-limit-bytes 1073741824
eval-depth-limit 10000
language-library foundation/sexp-lang
capability unprivileged-namespaces present
hidden-path $toolchains
EOF
    cp "$configuration" "$c/config.valid"
}

show_toolchains() {
    grep -Fvx "hidden-path $toolchains" "$c/config.valid" > "$configuration"
}

# Every invocation has its own output/trace. A timeout is a harness failure,
# regardless of the status the case expects from the command.
places() {
    tag=$1
    output=$c/$tag.output
    trace=$c/traces/$tag
    syscalls=$c/syscalls/$tag
}
check_writable_paths() (
    option=
    for argument do
        if [ -n "$option" ]; then
            case "$argument" in
                --*) ;;
                *)
                    resolved=$(realpath -m -- "$argument") || die "cannot resolve $option: $argument"
                    case "$resolved" in
                        "$suite/"*) ;;
                        /t) test "$option:$tag" = --trace:trace-root &&
                                test "$builder" = "$wrapper" && test -s "$wrapper.trace" ||
                                die "unsafe $option: $argument" ;;
                        *) die "unsafe $option: $argument" ;;
                    esac
                    option=
                    continue ;;
            esac
        fi
        case "$argument" in
            --work|--passes|--out|--store|--index|--scratch|--trace) option=$argument ;;
            *) option= ;;
        esac
    done
)
invoke_observed() {
    # Even invalid relative options must resolve only in a disposable directory.
    cd "$c"
    set -- "$command" "$@"
    case "$inherited" in
        ignored-child)
            set -- "$perl" -e '$SIG{CHLD} = "IGNORE"; exec @ARGV or die "exec: $!\n"' "$@" ;;
        broken-pipe)
            set -- "$perl" -e '
                pipe my $read, my $write or die "pipe: $!\n";
                close $read or die "close: $!\n";
                open STDOUT, ">&", $write or die "dup: $!\n";
                close $write or die "close: $!\n";
                exec @ARGV or die "exec: $!\n";
            ' "$@" ;;
    esac
    set -- "$perl" "$here/observe.pl" exec-request "$c/$tag.command-pid" "$@"
    tracer=0
    case "$traced" in
        yes) tracer=1
             set -- "$strace" -ff -q -s 4096 -yy \
                 -e trace=%process,%file,unshare,flock -o "$syscalls" "$@" ;;
        live) tracer=1
              set -- "$strace" -ff -q -s 4096 -yy \
                  -e trace=%process,%file,unshare,write -o "$syscalls" "$@" ;;
    esac
    intentional_kill=0
    if [ "$tag" = command-killed ]; then intentional_kill=1; fi
    exec "$perl" "$here/observe.pl" reap "$c/$tag" "$tracer" "$intentional_kill" "$request_timeout_ms" "$@"
}
invoke() (
    mkdir -p "$c/observation" || exit 125
    before=$c/observation/$tag
    work_arg= passes_arg= out_arg= store_arg= index_arg= scratch_arg=
    option=
    for argument do
        case "$option:$argument" in
            work:/*) work_arg=$(realpath -m -- "$argument") || exit 125 ;;
            passes:/*) passes_arg=$(realpath -m -- "$argument") || exit 125 ;;
            out:/*) out_arg=$(realpath -m -- "$argument") || exit 125 ;;
            store:/*) store_arg=$(realpath -m -- "$argument") || exit 125 ;;
            index:/*) index_arg=$(realpath -m -- "$argument") || exit 125 ;;
            scratch:/*) scratch_arg=$(realpath -m -- "$argument") || exit 125 ;;
        esac
        case "$argument" in
            --work|--passes|--out|--store|--index|--scratch) option=${argument#--} ;;
            *) option= ;;
        esac
    done
    cd "$c" || exit 125
    check_writable_paths "$@" || exit 125
    observe filesystem before "$before" "$c" "$suite" "$work_arg" "$passes_arg" "$out_arg" || exit 125
    request_status=0
    (invoke_observed "$@") || request_status=$?
    observe filesystem after "$before" "$c" "$suite" "$work_arg" "$passes_arg" "$out_arg" \
        "$request_status" "$builder" "$index_arg" "$scratch_arg" "$@" || exit 125
    if [ "$traced" != no ]; then
        observe creations "$syscalls" "$command" "$builder" "$packager" "$c" \
            "$work_arg" "$passes_arg" "$out_arg" "$store_arg" > "$before.creations" || exit 125
    fi
    exit "$request_status"
)
invoke_request() {
    # Prepend the option/value pairs in reverse synopsis order. Matrices may
    # omit or override one of them without shell evaluation of any argument.
    for option in out work trace scratch passes index store package-config hlab-package build-config \
                  hlab-build revision workspace config; do
        [ "$option" != "$omit" ] || continue
        case "$option" in
            out) value=$output ;;
            work) value=$work_path ;;
            trace) value=$trace ;;
            scratch) value=$scratch ;;
            passes) value=$passes ;;
            index) value=$index ;;
            store) value=$store ;;
            package-config) value=$c/package-config ;;
            hlab-package) value=$packager ;;
            build-config) value=$c/build-config ;;
            hlab-build) value=$builder ;;
            revision) value=$revision ;;
            workspace) value=$ws ;;
            config) value=$configuration ;;
        esac
        [ "$option" != "$replace_option" ] || value=$replace_value
        set -- "--$option" "$value" "$@"
    done
    invoke run "$@"
}
start_request() {
    places "$1"; shift
    printf 'request %s\n' "$tag" >&2
    (invoke_request "$@") > "$c/$tag.out" 2> "$c/$tag.err" < /dev/null &
    job=$!
}
await_request() {
    status=0
    wait "$job" || status=$?
    if [ "$status" -eq 124 ]; then die "$tag: harness timeout"; fi
    if [ "$status" -eq 125 ]; then
        cat "$c/$tag.err" "$c/$tag.processes" >&2
        die "$tag: request observation failed"
    fi
}
request() { start_request "$@"; await_request; }
raw() {
    places "$1"; shift
    status=0
    (invoke "$@") > "$c/$tag.out" 2> "$c/$tag.err" < /dev/null || status=$?
}
expect_status() {
    if [ "$status" -ne "$1" ]; then
        cat "$c/$tag.out" "$c/$tag.err" >&2
        die "$tag: expected status $1, got $status"
    fi
}
diagnostic() {
    printf '%s\n' "$@" > "$c/$tag.expected-error"
    diff -u "$c/$tag.expected-error" "$c/$tag.err"
}
empty() {
    test -f "$1" && test ! -s "$1" || die "expected empty file: $1"
}
absent() {
    test ! -e "$1" && test ! -L "$1" || die "unexpected path: $1"
}
outside_run() {
    observe gone "$private" "$@" > "$c/$tag.remaining"
    empty "$c/$tag.remaining"
    if [ "$#" -gt 0 ]; then release_snapshot; fi
    find "$private" -mindepth 1 -maxdepth 1 -printf '%f\n' > "$c/$tag.work-files"
    if grep -Ev '^(requests|package|run)$' "$c/$tag.work-files"; then
        die "$tag: unexpected entry of work directory"
    fi
    if [ -d "$private/package" ]; then
        find "$private/package" -mindepth 1 -print > "$c/$tag.package-files"
        empty "$c/$tag.package-files"
    fi
}
preflight() {
    expect_status 2
    diagnostic "error $1"
    empty "$c/$tag.out"
    absent "$output"
    absent "$trace"
    outside_run
}

case_usage() {
    setup usage
    raw no-command
    preflight 'usage expected run'
    raw wrong-command build
    preflight 'usage expected run'
    raw unknown run --unknown "$c/unused"
    preflight 'usage unknown or duplicate option --unknown'
    raw duplicate run --config "$configuration" --config "$c/unused"
    preflight 'usage unknown or duplicate option --config'
    raw no-value run --config
    preflight 'usage missing value for --config'
    raw option-value run --config --workspace "$c/unused"
    preflight 'usage missing value for --config'
    raw left-to-right run --workspace relative --unknown "$c/unused"
    preflight 'usage expected absolute path for --workspace'
    raw missing-first run
    preflight 'usage missing --config'
    for option in config workspace revision hlab-build build-config hlab-package package-config store index passes scratch trace work out; do
        omit=$option
        request "missing-$option" corpus-systemtest:passes
        preflight "usage missing --$option"
        omit=
        [ "$option" != revision ] || continue
        replace_option=$option replace_value=relative
        request "relative-$option" corpus-systemtest:passes
        preflight "usage expected absolute path for --$option"
        replace_option=
    done
    replace_option=revision replace_value='bad revision'
    request revision corpus-systemtest:passes
    preflight 'usage invalid revision'
    replace_option=
    request invalid-label corpus-systemtest:UPPER
    preflight 'usage unexpected argument corpus-systemtest:UPPER'
    request no-label
    preflight 'usage expected a scenario label'

    # These three refusals belong to mkdir under the request lock.
    mkdir "$c/existing"
    : > "$c/parent-file"
    replace_option=out
    for problem in existing missing-parent non-directory-parent; do
        case $problem in
            existing)
                replace_value=$c/existing
                reason="--out $replace_value already exists" ;;
            missing-parent)
                replace_value=$c/not-there/out
                reason="--out $replace_value: No such file or directory" ;;
            non-directory-parent)
                replace_value=$c/parent-file/out
                reason="--out $replace_value: Not a directory" ;;
        esac
        request "$problem" corpus-systemtest:passes
        preflight "usage $reason"
    done
}

case_config() {
    setup config
    rm "$configuration"
    request unreadable corpus-systemtest:passes
    preflight "config $configuration: No such file or directory"
    mkdir "$configuration"
    request config-is-directory corpus-systemtest:passes
    preflight 'config Is a directory'
    rmdir "$configuration"
    printf 'test-config 1' > "$configuration"
    request missing-final-lf corpus-systemtest:passes
    preflight "config $configuration: missing final LF"

    for keyword in test-config eval-time-limit-ms eval-memory-limit-bytes eval-depth-limit language-library; do
        sed "/^$keyword /d" "$c/config.valid" > "$configuration"
        missing=$keyword
        if [ "$keyword" = test-config ]; then missing='test-config 1'; fi
        request "missing-$keyword" corpus-systemtest:passes
        preflight "config $configuration: missing $missing"
    done
    printf 'test-config 1\n' > "$configuration"
    request limits-first corpus-systemtest:passes
    preflight "config $configuration: missing eval-time-limit-ms"
    for line in 1 2 3 4 5 6 7; do
        cp "$c/config.valid" "$configuration"
        sed -n "${line}p" "$c/config.valid" >> "$configuration"
        request "duplicate-$line" corpus-systemtest:passes
        preflight "config $configuration: malformed or duplicate line 8"
    done
    cp "$c/config.valid" "$configuration"
    printf 'namespace-project %s\n' "$c/external/system/check" "$c/external/system/check" >> "$configuration"
    request duplicate-namespace corpus-systemtest:passes
    preflight "config $configuration: malformed or duplicate line 9"

    for problem in version time-malformed time-zero memory-overflow depth-overflow library-parent \
                   namespace-relative hidden-relative hidden-dot-dot capability-name capability-state \
                   unknown blank comment nul utf8; do
        cp "$c/config.valid" "$configuration"
        line=8
        case "$problem" in
            version) line=1; sed '1s/ 1$/ 2/' "$c/config.valid" > "$configuration" ;;
            time-malformed) line=2; sed '2s/ 60000$/ 60000ms/' "$c/config.valid" > "$configuration" ;;
            time-zero) line=2; sed '2s/ 60000$/ 0/' "$c/config.valid" > "$configuration" ;;
            memory-overflow) line=3; sed '3s/ 1073741824$/ 18446744073709551616/' "$c/config.valid" > "$configuration" ;;
            depth-overflow) line=4; sed '4s/ 10000$/ 10001/' "$c/config.valid" > "$configuration" ;;
            library-parent) line=5; sed '5s| foundation/sexp-lang$| ../escape|' "$c/config.valid" > "$configuration" ;;
            namespace-relative) printf 'namespace-project system/check\n' >> "$configuration" ;;
            hidden-relative) printf 'hidden-path relative\n' >> "$configuration" ;;
            hidden-dot-dot) printf 'hidden-path %s/directory/../bad\n' "$c" >> "$configuration" ;;
            capability-name) printf 'capability 2bad present\n' >> "$configuration" ;;
            capability-state) printf 'capability some-feature maybe\n' >> "$configuration" ;;
            unknown) printf 'unknown thing\n' >> "$configuration" ;;
            blank) printf '\n' >> "$configuration" ;;
            comment) printf '# comment\n' >> "$configuration" ;;
            nul) printf 'hidden-path %s/prefix\000suffix\n' "$c" >> "$configuration" ;;
            utf8) printf 'hidden-path %s/prefix\377suffix\n' "$c" >> "$configuration" ;;
        esac
        request "$problem" corpus-systemtest:passes
        preflight "config $configuration: malformed or duplicate line $line"
    done
}

case_overlaps() {
    setup overlaps
    # Dedicated collision targets. In particular no pair may point at a
    # host directory: even a broken command only sees disposable paths.
    store=$c/local-store index=$c/local-index scratch=$c/local-scratch
    for name in workspace store index scratch work passes out; do
        place=$c/overlap-$name
        mkdir "$place"
        if [ "$name" != work ]; then mkdir "$place/child"; fi
        ln -s "$place" "$place-alias"
        case $name in
            workspace) ws=$place ;;
            store) store=$place ;;
            index) index=$place ;;
            scratch) scratch=$place ;;
            work) work_path=$place; private=$place ;;
            passes) passes=$place ;;
            out) out_base=$place ;;
        esac
    done
    # For each ordered pair test both equal paths and a resolved descendant.
    for name in work passes out; do
        for other in workspace store index scratch work passes out; do
            [ "$name" != "$other" ] || continue
            for suffix in '' /child; do
                given=$c/overlap-$other-alias$suffix
                replace_option=$name replace_value=$given
                if [ "$other" = out ]; then
                    # Here the unmodified --out is the containing directory.
                    forced_out=$out_base
                else
                    forced_out=
                fi
                status=0
                places "$name-$other${suffix:+-child}"
                if [ -n "$forced_out" ]; then output=$forced_out; fi
                (invoke_request corpus-systemtest:passes) > "$c/$tag.out" 2> "$c/$tag.err" || status=$?
                expect_status 2
                # With equality the earliest checked option reports the collision.
                if [ -z "$suffix" ] && [ "$name" = passes ] && [ "$other" = work ]; then
                    diagnostic "error usage --work $c/overlap-work is inside --passes $given"
                elif [ -z "$suffix" ] && [ "$name" = out ] && { [ "$other" = work ] || [ "$other" = passes ]; }; then
                    diagnostic "error usage --$other $c/overlap-$other is inside --out $given"
                else
                    diagnostic "error usage --$name $given is inside --$other $c/overlap-$other"
                fi
                empty "$c/$tag.out"
                absent "$trace"
                absent "$private/run"
            done
        done
    done
    replace_option=out replace_value=$c/overlap-workspace-alias/new-out
    request unborn-out corpus-systemtest:passes
    preflight "usage --out $replace_value is inside --workspace $ws"
    absent "$ws/new-out"
    replace_option=passes replace_value=$c/overlap-store-alias/new-passes
    request unborn-passes corpus-systemtest:passes
    preflight "usage --passes $replace_value is inside --store $store"
    absent "$store/new-passes"

    printf 'test-config 1' > "$configuration"
    request configuration-before-overlap corpus-systemtest:passes
    preflight "config $configuration: missing final LF"
    request command-line-before-configuration bad-label
    preflight 'usage unexpected argument bad-label'
}

case_work_directory() {
    setup work-directory
    traced=yes
    mkdir "$private/run" "$private/requests" "$private/package"
    printf 'keep this run\n' > "$private/run/owned"
    printf 'the first foreign file\n' > "$private/a-foreign"
    printf 'another foreign file\n' > "$private/z-foreign"
    snapshot_tree "$private" > "$c/before"
    request foreign-file corpus-systemtest:passes
    expect_status 2
    diagnostic "error usage --work $private holds a-foreign, which the test command did not make"
    empty "$c/$tag.out"
    absent "$output"
    absent "$trace"
    if grep -q '^flock(' "$syscalls".*; then die "$tag: the command tried to lock the work directory"; fi
    snapshot_tree "$private" > "$c/after"
    cmp "$c/before" "$c/after"

    rm "$private/a-foreign" "$private/z-foreign"
    request only-command-entries corpus-systemtest:passes
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:passes passes'
    outside_run

    replace_option=work replace_value=$c/not-directory
    printf 'regular file\n' > "$replace_value"
    request not-directory corpus-systemtest:passes
    expect_status 1
    diagnostic "error system $replace_value: Not a directory"
    empty "$c/$tag.out"
    absent "$output"
    absent "$trace"
    printf 'regular file\n' > "$c/file.expected"
    cmp "$c/file.expected" "$replace_value"

    replace_value=$c/missing-work
    request missing-directory corpus-systemtest:passes
    expect_status 1
    diagnostic "error work command: realpath $replace_value: No such file or directory"
    empty "$c/$tag.out"
    absent "$output"
    absent "$trace"
    absent "$replace_value"
}

runs() {
    observe runs "$c/$tag.out" > "$c/$tag.runs"
    # Keep the actual keys in the evidence; compare the canonical lines with
    # exactly the key removed, preserving order, spaces and the capability.
    sed -E 's/ [0-9a-f]{64}( |$)/\1/' "$c/$tag.runs" > "$c/$tag.verdicts"
    : > "$c/$tag.expected-verdicts"
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$@" > "$c/$tag.expected-verdicts"
    fi
    diff -u "$c/$tag.expected-verdicts" "$c/$tag.verdicts"
}
trace_events() {
    observe trace "$syscalls" "$command" "$builder" "$packager" "$private" \
        "$index" "$scratch" "$trace" > "$c/$tag.events"
}
events() {
    trace_events
    : > "$c/$tag.expected-events"
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$@" > "$c/$tag.expected-events"
    fi
    diff -u "$c/$tag.expected-events" "$c/$tag.events"
}
no_actions() {
    if [ -e "$trace" ] && grep -Eq '^(request|result) ' "$trace"; then
        die "$tag: a build action ran"
    fi
    if grep -Eq '^(executed|failed|skipped|rejected) ' "$c/$tag.out"; then
        die "$tag: unexpected build action line"
    fi
}
no_planned_runs() {
    runs
    outside_run
    absent "$passes"
    find "$output" -mindepth 1 -print > "$c/$tag.output-files"
    empty "$c/$tag.output-files"
}
site() {
    # The needle is unique in the authored fixture; the column is one-based.
    awk -v needle="$2" '
        index($0, needle) { print FILENAME ":" FNR ":" index($0, needle); count++ }
        END { if (count != 1) exit 1 }
    ' "$1"
}

case_signals() {
    setup signals
    inherited=ignored-child
    # A cold run exercises waits for the build, candidate, install and holder.
    request ignored-sigchld build-systemtest:installed-evaluates
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass build-systemtest:installed-evaluates installed-evaluates'
    outside_run

    inherited=broken-pipe
    request broken-pipe-build corpus-systemtest:passes
    expect_status 1
    empty "$c/$tag.out"
    diagnostic 'error build hlab-build artifacts for project corpus-systemtest was killed by signal 13'
    outside_run

    make_proxy quiet-build
    builder=$wrapper
    : > "$wrapper.quiet"
    request broken-pipe-outcome corpus-systemtest:passes
    expect_status 1
    empty "$c/$tag.out"
    diagnostic 'error system Broken pipe'
    result=$output/corpus-systemtest/passes/passes
    statement "$result" pass
    outside_run
}

case_planning() {
    setup planning
    traced=yes
    testfile=$project/test.sexp
    source=$project/tests/modules/plan.sexp
    cp "$testfile" "$c/valid-test"
    planning_does_not_call
    for problem in missing-scenario unknown-backend missing-test unheld parameter operation arity \
                   missing-namespace misplaced-namespace exporting-namespace top-level \
                   unknown-target private-target engine-failure nonexistent-artifact missing-package; do
        cp "$c/valid-test" "$testfile"
        rm -f "$project/modules/plan.sexp"
        cat > "$source" <<'EOF'
(ns corpus.plan
  (:require [sexp-lang.test :refer [deftest]]
            [test.scenario :as t]))
(deftest expected [] nil)
EOF
        fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"])'
        case "$problem" in
            missing-scenario) fields= ;;
            unknown-backend) fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"] :backend "missing")' ;;
            missing-test) fields='(assoc corpus :namespace "corpus.plan" :tests ["absent"])' ;;
            unheld) printf '%s\n' '(deftest unheld [] nil)' >> "$source" ;;
            parameter) sed -i 's/expected \[\]/expected [undeclared]/' "$source" ;;
            operation) sed -i '/^(deftest /c\(def unexpected (fn* [log] (t/unknown log)))' "$source" ;;
            arity) sed -i '/^(deftest /c\(def unexpected (fn* [] (t/start)))' "$source" ;;
            missing-namespace) rm "$source" ;;
            misplaced-namespace)
                mkdir -p "$project/modules"
                mv "$source" "$project/modules/plan.sexp" ;;
            exporting-namespace) sed -i '1s/$/ {:export :public}/' "$source" ;;
            top-level) printf '%s\n' '(def before (t/start nil {} 10))' >> "$source" ;;
            unknown-target)
                fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"] :runner "corpus-systemtest:missing")' ;;
            private-target)
                fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"] :runner "build-cli:hlab-build")' ;;
            nonexistent-artifact)
                fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"]
  :environments {"box" [{:path "file" :target "corpus-systemtest:data" :artifact "missing"}]})' ;;
            missing-package)
                fields='(assoc corpus :namespace "corpus.plan" :tests ["expected"]
  :environments {"box" [{:directory "." :packages ["corpus-systemtest:missing"]
                         :platform "x86_64-unknown-linux-gnu"}]})' ;;
        esac
        if [ -n "$fields" ]; then
            printf '\n(defscenario z-refuse %s)\n' "$fields" >> "$testfile"
            at=$(site "$testfile" 'z-refuse')
        fi
        # Reverse request order. The first, valid scenario would otherwise
        # pass and publish, which must not happen when the second is refused.
        if [ "$problem" = engine-failure ]; then
            builder=$c/failing-builder
            cat > "$builder" <<'EOF'
#!/bin/sh
printf '%s\n' 'error execution: fixture engine failure' >&2
exit 1
EOF
            chmod 0755 "$builder"
            request "$problem" corpus-systemtest:z-refuse
        else
            request "$problem" corpus-systemtest:z-refuse corpus-systemtest:reuse-control
        fi
        expect_status 1
        no_planned_runs
        chain='  loading corpus.plan for the scenario corpus-systemtest:z-refuse'
        case "$problem" in
            missing-scenario) diagnostic 'error test unknown scenario corpus-systemtest:z-refuse' ;;
            unknown-backend) diagnostic "error test $at: scenario z-refuse: unknown backend \"missing\"" ;;
            missing-test) diagnostic "error test $at: scenario z-refuse: corpus.plan defines no test absent" ;;
            unheld)
                loc=$(site "$source" 'unheld')
                diagnostic "error test $loc: corpus.plan/unheld is a test that no scenario of corpus-systemtest holds" ;;
            parameter)
                loc=$(site "$source" 'expected')
                diagnostic "error test $loc: corpus.plan/expected: the parameter undeclared is neither an environment of the scenario z-refuse nor one of log, clock" ;;
            operation)
                loc=$(site "$source" 't/unknown')
                diagnostic "error evaluation-analysis $loc: unresolved symbol: t/unknown" "$chain" ;;
            arity)
                loc=$(site "$source" '(t/start')
                diagnostic "error evaluation-analysis $loc: wrong number of arguments (0) passed to start" "$chain" ;;
            missing-namespace)
                diagnostic "error evaluation-load $at: namespace corpus.plan cannot be found: no project of product corpus has modules/plan.sexp" "$chain" ;;
            misplaced-namespace)
                diagnostic "error test $at: scenario z-refuse: corpus.plan is not under tests/modules of corpus-systemtest" ;;
            exporting-namespace)
                diagnostic "error test $source:1:1: corpus.plan is under tests/modules and states an :export" ;;
            top-level)
                loc=$(site "$source" '(t/start')
                diagnostic "error evaluation-runtime $loc: start: argument 1: expected an environment, got nil" \
                    "  in start ($loc)" "$chain" ;;
            unknown-target|private-target)
                if [ "$problem" = unknown-target ]; then
                    graph='error graph consumer corpus-systemtest: unknown target corpus-systemtest:missing'
                else
                    graph='error graph consumer corpus-systemtest: dependency build-cli:hlab-build has product visibility (build, not corpus)'
                fi
                diagnostic "$graph" "$graph" \
                    "error test $at: scenario z-refuse: hlab-build refused its labels or could not build them"
                events 'child build' 'child build' 'child build'
                continue ;;
            engine-failure)
                diagnostic 'error execution: fixture engine failure' \
                    "error test $at: scenario z-refuse: hlab-build refused its labels or could not build them"
                events 'child build'
                builder=$engine
                continue ;;
            nonexistent-artifact)
                diagnostic "error test $at: scenario z-refuse: environment \"box\": content 1: target corpus-systemtest:data exports no artifact \"missing\""
                events 'child build'
                continue ;;
            missing-package)
                diagnostic 'error package unknown package corpus-systemtest:missing' \
                    'error package hlab-package candidate exited with status 1'
                events 'child build' 'child package'
                continue ;;
        esac
        empty "$c/$tag.out"
        absent "$trace"
        events
    done
}

planning_does_not_call() {
    cat > "$source" <<'EOF'
(ns corpus.plan (:require [sexp-lang.test :refer [deftest]]))
(deftest never-returns [] (loop* [] (recur)))
EOF
    cat >> "$testfile" <<'EOF'
(defscenario a-never (assoc corpus :namespace "corpus.plan" :tests ["never-returns"]))
(defscenario z-refuse (assoc corpus :namespace "corpus.plan" :tests ["missing"]))
EOF
    sed -i 's/^eval-time-limit-ms .*/eval-time-limit-ms 20000/' "$configuration"
    request no-procedure corpus-systemtest:a-never corpus-systemtest:z-refuse
    expect_status 1
    awk '$1 == "elapsed-ms" {print; ok = $2 <= 10000} END {exit !ok}' "$c/$tag.processes" ||
        die "$tag: planning took more than 10000 ms"
    no_planned_runs
    diagnostic "error test $(site "$testfile" z-refuse): scenario z-refuse: corpus.plan defines no test missing"
    empty "$c/$tag.out"
    absent "$trace"
    events
    cp "$c/config.valid" "$configuration"
}

build_files() {
    operation=$1
    target=$2
    env -i "$engine" "$operation" --config "$c/build-config" --workspace "$ws" \
        --emit "$target" > "$target.stdout" 2> "$target.stderr"
    empty "$target.stderr"
}
build_target() {
    stage=$1; shift
    env -i "$engine" build --config "$c/build-config" --workspace "$ws" --store "$store" \
        --index "$index" --scratch "$scratch" --trace "$c/traces/$stage" --out "$c/$stage.build" \
        "$@" > "$c/$stage.build.out" 2> "$c/$stage.build.err"
    empty "$c/$stage.build.err"
}
case_effects() {
    setup effects
    cp "$project/build.sexp" "$c/base-build"
    sed 's/(:require /(:require [test.core] /' "$c/base-build" > "$project/build.sexp"
    build_files evaluate "$c/pure"
    build_files summarize "$c/with-tests.summary"
    build_target with-tests corpus-systemtest:probe
    mv "$project/test.sexp" "$c/base-test"
    build_files evaluate "$c/without-tests"
    build_files summarize "$c/without-tests.summary"
    build_target without-tests corpus-systemtest:probe
    cmp "$c/pure" "$c/without-tests"
    cmp "$c/with-tests.summary" "$c/without-tests.summary"
    diff -r "$c/with-tests.build" "$c/without-tests.build"
    if [ -f "$c/traces/without-tests" ]; then empty "$c/traces/without-tests"; fi

    sed 's/(:require /(:require [corpus.cases] /' "$c/base-build" > "$project/build.sexp"
    status=0
    env -i "$engine" evaluate --config "$c/build-config" --workspace "$ws" \
        --emit "$c/forbidden.bundle" > "$c/forbidden.out" 2> "$c/forbidden.err" || status=$?
    expect_status 1
    absent "$c/forbidden.bundle"
    empty "$c/forbidden.out"
    build_site=$(site "$project/build.sexp" '[corpus.cases]')
    printf '%s\n' \
        "error evaluation-load $build_site: namespace corpus.cases cannot be found: no project of product corpus has modules/cases.sexp" \
        "  evaluating $project/build.sexp" > "$c/forbidden.expected"
    diff -u "$c/forbidden.expected" "$c/forbidden.err"
    cp "$c/base-build" "$project/build.sexp"
    cp "$project/package.sexp" "$c/base-package"
    sed 's/(:require /(:require [test.scenario] /' "$c/base-package" > "$project/package.sexp"
    mkdir "$c/package-work"
    status=0
    env -i "$package" candidate --config "$c/package-config" --workspace "$ws" \
        --revision "$revision" --platform x86_64-unknown-linux-gnu --hlab-build "$engine" \
        --build-config "$c/build-config" --store "$store" --index "$index" --scratch "$scratch" \
        --trace "$c/traces/package-forbidden" --work "$c/package-work" corpus-systemtest:hlab-probe \
        > "$c/package-forbidden.out" 2> "$c/package-forbidden.err" || status=$?
    if [ "$status" -ne 1 ]; then die "package-file capability boundary returned $status"; fi
    loc=$(site "$ws/system/test-runner/modules/scenario.sexp" '[test.native')
    source=$(site "$project/package.sexp" '[test.scenario]')
    printf '%s\n' \
        "error evaluation-load $loc: namespace test.native cannot be found: no project of product test has modules/native.sexp" \
        "  required by package ($source)" "  evaluating $project/package.sexp" > "$c/package-forbidden.expected"
    diff -u "$c/package-forbidden.expected" "$c/package-forbidden.err"
    empty "$c/package-forbidden.out"
    absent "$c/traces/package-forbidden"
    cp "$c/base-package" "$project/package.sexp"
    sed 's/(:require /(:require [test.scenario] /' "$c/base-test" > "$project/test.sexp"
    loc=$(site "$ws/system/test-runner/modules/scenario.sexp" '[test.native')
    source=$(site "$project/test.sexp" '[test.scenario]')
    traced=yes
    request test-file corpus-systemtest:passes
    expect_status 1
    diagnostic "error evaluation-load $loc: namespace test.native cannot be found: test.native is native to the runner: a test file has no such namespace" \
        "  required by test ($source)" "  evaluating $project/test.sexp"
    no_planned_runs
    events
}

snapshot_tree() (
    cd "$1"
    find . -printf '%y %m %P\n' | sort
    find . -type f -print0 | sort -z | xargs -0r sha256sum
)
statement() {
    result=$1 class=$2
    {
        printf 'test-statement 1\nclass %s\n' "$class"
        if [ "$#" -gt 2 ]; then printf 'reason %s\n' "$3"; fi
    } > "$c/$tag.expected-statement"
    diff -u "$c/$tag.expected-statement" "$result/statement"
}
output_modes() {
    find "$output" \( -type d ! -perm 0700 \) -o \( -type f ! -perm 0644 \) -o \
        \( ! -type d ! -type f \) > "$c/$tag.bad-modes"
    empty "$c/$tag.bad-modes"
}
result_files() {
    result=$1; shift
    find "$result" -mindepth 1 -maxdepth 1 -printf '%y %f\n' | sort > "$c/$tag.files"
    : > "$c/$tag.expected-files"
    if [ "$#" -gt 0 ]; then
        printf 'f %s\n' "$@" | sort > "$c/$tag.expected-files"
    fi
    diff -u "$c/$tag.expected-files" "$c/$tag.files"
    output_modes
}
report() {
    path=$1; shift
    observe report "$path/report" "$@" > "$c/$tag.events-read"
}
report_exact() {
    printf '%s\n' "$@" > "$c/$tag.expected-report"
    diff -u "$c/$tag.expected-report" "$c/$tag.events-read"
}
build_scenario() {
    scenario=$1 verb=$2
    observe runs "$c/$tag.out" > "$c/$tag.runs"
    # The build-systemtest specification gives the scenario names but does
    # not prescribe the names of their single deftests.
    test_name=$(awk -v verb="$verb" -v label="build-systemtest:$scenario" '
        $1 == verb && $2 == label && NF == 4 { print $3; good++ }
        END { if (NR != 1 || good != 1) exit 1 }
    ' "$c/$tag.runs")
    result=$output/build-systemtest/$scenario/$test_name
    test -d "$result"
    output_modes
    outside_run
}
case_installed_evaluates() {
    setup installed-evaluates
    # Use a cold action index here, even when another acceptance case warmed
    # the shared one, so the trace shows a build, publication, and a real hit.
    index=$c/cold-index
    traced=yes
    request cold build-systemtest:installed-evaluates
    expect_status 0
    empty "$c/$tag.err"
    build_scenario installed-evaluates pass
    statement "$result" pass
    result_files "$result" stdout stderr statement report environment-host.stdout environment-host.stderr
    report "$result"
    observe evaluation-engines "$c/$tag.events-read" > "$c/evaluation-engines"
    printf 'installed\nbuilt\nexport\n' > "$c/expected-evaluation-engines"
    diff -u "$c/expected-evaluation-engines" "$c/evaluation-engines"
    fixture=$ws/system/build-systemtest/fixtures/evaluation
    oracle=$c/host-oracle
    cp -R "$fixture/workspace" "$oracle"
    for path in foundation/sexp-lang system/build-engine system/sample; do
        mv "$oracle/$path/project.sexp" "$oracle/$path/build.sexp"
    done
    cp -R "$ws/foundation/sexp-lang/modules" "$oracle/foundation/sexp-lang/modules"
    mkdir "$oracle/system/build-engine/modules"
    for module in core engine files; do
        cp "$ws/system/build-engine/modules/$module.sexp" "$oracle/system/build-engine/modules/"
    done
    env -i "$engine" evaluate --config "$fixture/config" --workspace "$oracle" --emit "$c/oracle.bundle"
    observe streams "$c/$tag.events-read" "$result" host "$c/$tag.host"
    observe bundle "$c/$tag.host.3" > "$c/exported.bundle"
    cmp "$c/oracle.bundle" "$c/exported.bundle"
    "$cas" hash-blob < "$c/oracle.bundle" > "$c/oracle.digest"
    "$cas" hash-blob < "$c/exported.bundle" > "$c/exported.digest"
    cmp "$c/oracle.digest" "$c/exported.digest"
    size=$(wc -c < "$c/oracle.bundle")
    awk -v size="$size" '
        $1 == "operation" && $3 == "read-bytes" && $6 == "\"installed.bundle\"" {ordinal = $2; reads++}
        $1 == "done" && ordinal != "" && $2 == ordinal && $3 == "ok" && $4 == size {matches++}
        END {exit !(reads == 1 && matches == 1)}
    ' "$c/$tag.events-read"
    grep -Eq '^request ' "$trace"
    # P5, P6, install; only then may the holder start. The engine is the
    # command's first child, and the observer checks the command's own opens.
    trace_events
    grep '^child ' "$c/$tag.events" > "$c/$tag.children"
    printf '%s\n' 'child build' 'child package' 'child package' 'child holder' > "$c/$tag.expected-children"
    diff -u "$c/$tag.expected-children" "$c/$tag.children"
    test "$(grep -xc 'exec runner' "$c/$tag.events")" -eq 1
    first=$output
    first_lines=$c/$tag.runs

    request warm build-systemtest:installed-evaluates build-systemtest:installed-evaluates
    expect_status 0
    empty "$c/$tag.err"
    build_scenario installed-evaluates hit
    sed 's/^pass /hit /' "$first_lines" > "$c/$tag.expected-lines"
    diff -u "$c/$tag.expected-lines" "$c/$tag.runs"
    events 'child build' 'child package'
    no_actions
    diff -r "$first" "$output"
    snapshot_tree "$first" > "$c/cold.tree"
    snapshot_tree "$output" > "$c/warm.tree"
    cmp "$c/cold.tree" "$c/warm.tree"

    scratch=$c/other-scratch
    mkdir "$scratch"
    request other-scratch build-systemtest:installed-evaluates
    expect_status 0
    empty "$c/$tag.err"
    build_scenario installed-evaluates hit
    diff -u "$c/warm.expected-lines" "$c/$tag.runs"
    events 'child build' 'child package'
    grep -Eq '^request ' "$trace"
    diff -r "$first" "$output"
}
case_ordered_steps() {
    setup ordered-steps
    request first build-systemtest:ordered-steps
    expect_status 0
    empty "$c/$tag.err"
    build_scenario ordered-steps pass
    statement "$result" pass
    report "$result"
    grep -E '^(step-|log )' "$c/$tag.events-read" > "$c/steps"
    # Each body reports its own marker, so swapping or moving the logs
    # outside their steps fails even if the four step events stay in order.
    cat > "$c/expected-steps" <<'EOF'
step-begin "zeta"
log "inside zeta"
step-end "zeta" returned
step-begin "alpha"
log "inside alpha"
step-end "alpha" returned
EOF
    diff -u "$c/expected-steps" "$c/steps"
}
case_fresh_environments() {
    setup fresh-environments
    request first build-systemtest:fresh-environments
    expect_status 0
    empty "$c/$tag.err"
    build_scenario fresh-environments pass
    statement "$result" pass
    result_files "$result" stdout stderr statement report environment-box.stdout environment-box.stderr
    report "$result"
    awk '$1 == "done" && $3 == "started" {print $4}' "$c/$tag.events-read" > "$c/starts"
    printf '1\n2\n3\n' > "$c/expected-starts"
    diff -u "$c/expected-starts" "$c/starts"
    awk '
        $1 == "operation" && $3 == "read-file" && $4 == "\"box\"" && $5 == 2 &&
            $6 == "\"state/written.txt\"" { ordinal = $2; reads++ }
        $1 == "done" && ordinal != "" && $2 == ordinal &&
            $3 == "error" && $4 == ":test/no-file" { missing++ }
        END { exit !(reads == 1 && missing == 1) }
    ' "$c/$tag.events-read" || die 'start 2 did not report state/written.txt absent'
    grep -Eq '^operation [0-9]+ (read-file|read-bytes) "box" 3 "received/' "$c/$tag.events-read"
    observe streams "$c/$tag.events-read" "$result" box "$c/$tag.box"
    while read -r number start exit_code out_bytes err_bytes; do
        test "$exit_code:$err_bytes" = 0:0
        if [ "$out_bytes" -ne 0 ]; then
            printf 'start %s\n' "$start"
            cat "$c/$tag.box.$number"
        fi
    done < "$c/$tag.box.runs" > "$c/observed-views"
    cat > "$c/expected-views" <<'EOF'
start 1
state/written.txt: written in first
state/fixture.txt: changed fixture
start 2
state/written.txt: absent
state/fixture.txt: original fixture
start 1
state/second.txt: absent
start 3
received/written.txt: written in first
received/fixture.txt: changed fixture
start 1
state/fixture.txt: changed fixture
EOF
    diff -u "$c/expected-views" "$c/observed-views"
}

case_build_systemtest() {
    setup build-systemtest
    show_toolchains
    # A cold host build precedes the scenario's own 110-second soft deadline.
    request_timeout_ms=240000
    for ending in pass hit; do
        request "$ending" build-systemtest:witness-starts build-systemtest:ordered-steps \
            build-systemtest:installed-evaluates \
            build-systemtest:inspector build-systemtest:fresh-environments build-systemtest:distribution
        expect_status 0
        empty "$c/$tag.err"
        runs "$ending build-systemtest:distribution distribution" \
             "$ending build-systemtest:distribution distribution-builds" \
             "$ending build-systemtest:fresh-environments fresh-environments" \
             "$ending build-systemtest:inspector inspector-same" \
             "$ending build-systemtest:inspector inspector-elf" \
             "$ending build-systemtest:inspector inspector-elf-version" \
             "$ending build-systemtest:inspector inspector-elf-section-offset" \
             "$ending build-systemtest:inspector inspector-elf-load-range" \
             "$ending build-systemtest:inspector inspector-elf-symbol-range" \
             "$ending build-systemtest:inspector inspector-find" \
             "$ending build-systemtest:installed-evaluates installed-evaluates" \
             "$ending build-systemtest:ordered-steps ordered-steps" \
             "$ending build-systemtest:witness-starts witness-starts"
        output_modes
        outside_run
        traced=yes
    done
    no_actions
    events 'child build' 'child package'
    sed 's/^pass /hit /' "$c/pass.runs" > "$c/expected-hit"
    cmp "$c/expected-hit" "$c/hit.runs"
    diff -r "$c/pass.output" "$c/hit.output"
}

case_capability() {
    setup capability
    traced=yes
    sed 's/ present$/ absent/' "$c/config.valid" > "$configuration"
    request absent corpus-systemtest:reuse-control
    expect_status 1
    runs 'unavailable corpus-systemtest:reuse-control zeta unprivileged-namespaces' \
         'unavailable corpus-systemtest:reuse-control alpha unprivileged-namespaces'
    diagnostic 'error test corpus-systemtest:reuse-control zeta: host capability unprivileged-namespaces is stated absent' \
               'error test corpus-systemtest:reuse-control alpha: host capability unprivileged-namespaces is stated absent'
    for test_name in zeta alpha; do
        result_files "$output/corpus-systemtest/reuse-control/$test_name"
    done
    events 'child build'
    outside_run
    snapshot_tree "$passes" > "$c/empty-index"
    test "$(find "$passes" -type f -printf '%P\n')" = format
    printf 'test-engine-pass-index 1\n' > "$c/format"
    cmp "$c/format" "$passes/format"

    sed '/^capability /d' "$c/config.valid" > "$configuration"
    request unstated corpus-systemtest:reuse-control
    expect_status 2
    runs
    diagnostic "error config $configuration: missing capability unprivileged-namespaces, which backend process requires"
    events
    outside_run
    snapshot_tree "$passes" > "$c/still-empty-index"
    cmp "$c/empty-index" "$c/still-empty-index"

    cp "$c/config.valid" "$configuration"
    request present corpus-systemtest:reuse-control
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:reuse-control zeta' 'pass corpus-systemtest:reuse-control alpha'
    awk '{print $4}' "$c/absent.runs" > "$c/absent.keys"
    awk '{print $4}' "$c/$tag.runs" > "$c/present.keys"
    cmp "$c/absent.keys" "$c/present.keys"
    outside_run

    sort -r "$c/config.valid" | sed 's/ present$/ absent/' > "$configuration"
    request hit corpus-systemtest:reuse-control
    expect_status 0
    empty "$c/$tag.err"
    runs 'hit corpus-systemtest:reuse-control zeta' 'hit corpus-systemtest:reuse-control alpha'
    sed 's/^pass /hit /' "$c/present.runs" > "$c/$tag.expected-keys"
    cmp "$c/$tag.expected-keys" "$c/$tag.runs"
    events 'child build'
    no_actions
    diff -r "$c/present.output" "$output"
}

gate=work/backend/environments/1
monotonic_seconds() {
    perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -e 'print int clock_gettime(CLOCK_MONOTONIC)'
}
take_snapshot() {
    snapshot_pin=$c/observation/$tag.namespaces
    "$perl" "$here/observe.pl" snapshot "$private/run/supervision" "$job" "$syscalls" "$1" \
        "$snapshot_pin" > "$c/$tag.live" 2> "$snapshot_pin.err" &
    snapshot_job=$!
    while [ ! -f "$snapshot_pin.ready" ]; do
        if ! kill -0 "$snapshot_job" 2>/dev/null; then
            cat "$snapshot_pin.err" >&2
            die "$tag: could not pin the live namespace identities"
        fi
        sleep .02
    done
}
release_snapshot() {
    : > "$snapshot_pin.release"
    wait "$snapshot_job"
    snapshot_job=
}
wait_live() {
    previous=${1-}
    deadline=$(( $(monotonic_seconds) + 85 ))
    # 85 seconds allows cold builds to finish; the gate itself gives the
    # observer 25 seconds under the scenario's 30-second soft deadline.
    while ! { { [ -z "$previous" ] ||
                   { [ -s "$private/run/supervision" ] && ! cmp -s "$previous" "$private/run/supervision"; }; } &&
        [ -f "$private/run/$gate/ready" ] &&
        [ -s "$private/run/out/environment-box.stdout" ] &&
        [ -s "$private/run/out/environment-box.stderr" ]; }; do
        if ! kill -0 "$job" 2>/dev/null || [ "$(monotonic_seconds)" -ge "$deadline" ]; then
            cat "$c/$tag.err" >&2
            die "$tag: the gate did not reach a running command with both streams"
        fi
        sleep .03
    done
    printf 'gate stdout\n' > "$c/gate.stdout"
    printf 'gate stderr\n' > "$c/gate.stderr"
    cmp "$c/gate.stdout" "$private/run/out/environment-box.stdout"
    cmp "$c/gate.stderr" "$private/run/out/environment-box.stderr"
    # The fixture uses only shell builtins. The observer creates the two
    # pipes after the ready marker; both shells block until a writer opens
    # the pipe. Only the main shell is released in a successful retry.
    mkfifo "$private/run/$gate/release" "$private/run/$gate/child-gate"
    cp "$private/run/supervision" "$c/$tag.supervision"
    take_snapshot command
    grep -q '^mount ' "$c/$tag.live"
    cp "$private/run/out/report" "$c/$tag.live-report"
    find "$private/run" -printf '%y %m %P\n' | sort > "$c/$tag.live-files"
    test -s "$c/$tag.live-files"
}
release_gate() {
    timeout 5s sh -c 'printf "%s\n" resume > "$1"' sh "$private/run/$gate/release"
}
kill_live() {
    observe signal "$c/$tag.live" "$1" > "$c/$tag.trigger"
}
stop_case_children() {
    # A fixture might fail before the observer can identify a target. Let
    # the bounded invocation collect it, rather than signalling an unverified PID.
    if [ -n "${job-}" ]; then wait "$job" 2>/dev/null || :; fi
    if [ -n "${snapshot_job-}" ]; then release_snapshot || :; fi
}
wait_runner() {
    deadline=$(( $(monotonic_seconds) + 85 ))
    while ! { [ -s "$private/run/supervision" ] &&
        grep -Eq '^[0-9]+ called$' "$private/run/out/report" 2>/dev/null; }; do
        if ! kill -0 "$job" 2>/dev/null || [ "$(monotonic_seconds)" -ge "$deadline" ]; then
            cat "$c/$tag.err" >&2
            die "$tag: the runner never reached the scenario procedure"
        fi
        sleep .02
    done
    cp "$private/run/supervision" "$c/$tag.supervision"
    take_snapshot runner
}
check_corpus_refs() {
    name=$1 test_name=$2 class=$3
    expect_status 1
    if [ "$class" = unavailable ]; then
        runs "unavailable corpus-systemtest:$name $test_name unprivileged-namespaces"
    else
        runs "$class corpus-systemtest:$name $test_name"
    fi
    snapshot_tree "$passes" > "$c/$tag.index"
    cmp "$c/corpus-baseline.index" "$c/$tag.index"
    snapshot_tree "$store" > "$c/$tag.store"
    cmp "$c/corpus-baseline.store" "$c/$tag.store"
    result=$output/corpus-systemtest/$name/$test_name
    test -d "$result"
}
case_corpus() {
    setup corpus
    trap stop_case_children EXIT
    traced=yes
    request passes corpus-systemtest:passes
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:passes passes'
    result=$output/corpus-systemtest/passes/passes
    result_files "$result" stdout stderr statement report
    statement "$result" pass
    report "$result"
    report_exact 'start "corpus-systemtest:passes" "corpus.cases" "passes" "process"' called returned 'end pass'
    events 'child build' 'made run directory' 'child holder' 'exec runner'
    outside_run
    snapshot_tree "$passes" > "$c/corpus-baseline.index"
    snapshot_tree "$store" > "$c/corpus-baseline.store"

    for name in failing-assertion uncaught-error exceeded-deadline outlasted-grace; do
        case "$name" in
            failing-assertion|uncaught-error)
                class=failure
                request "$name" "corpus-systemtest:$name" ;;
            *)
                class=timeout
                start_request "$name" "corpus-systemtest:$name"
                observe deadlines "$private" "$job" "$name" > "$c/$tag.timing" 2>&1 &
                timing_job=$!
                wait_runner
                if ! wait "$timing_job"; then
                    cat "$c/$tag.timing" >&2
                    die "$tag: documented deadline bound failed"
                fi
                await_request
                cat "$c/$tag.timing" ;;
        esac
        check_corpus_refs "$name" "$name" "$class"
        if [ "$name" = outlasted-grace ]; then report "$result" unfinished; else report "$result"; fi
        start="start \"corpus-systemtest:$name\" \"corpus.cases\" \"$name\" \"process\""
        case "$name" in
            failing-assertion)
                reason='assertion failed: (= 1 2) (expected: 1, actual: 2)'
                statement "$result" failure "$reason"
                report_exact "$start" called \
                    "error :test/failure \"$reason\" \"{:actual 2 :expected 1 :form (= 1 2)}\" \"modules/corpus/cases.sexp:8:3\"" \
                    'end failure' ;;
            uncaught-error)
                reason='corpus outer'
                statement "$result" failure "$reason"
                report_exact "$start" called \
                    'error :user "corpus outer" "{:detail 23}" "modules/corpus/cases.sexp:14:7"' \
                    'cause :user "corpus inner" "{:detail 17}" "modules/corpus/cases.sexp:12:5"' \
                    'end failure' ;;
            exceeded-deadline)
                reason='the soft deadline of 3000 ms was reached'
                statement "$result" timeout "$reason"
                report_exact "$start" called soft-deadline 'log "soft cleanup"' 'end timeout' ;;
            outlasted-grace)
                reason='the program had not ended after 6000 ms'
                absent "$result/statement"
                report_exact "$start" called soft-deadline 'log "hard cleanup began"' \
                    'operation 1 sleep 86400000' ;;
        esac
        diagnostic "error test corpus-systemtest:$name $name: $reason"
        if [ "$name" = outlasted-grace ]; then
            result_files "$result" stdout stderr report
        else
            result_files "$result" stdout stderr statement report
        fi
        empty "$result/stdout"
        empty "$result/stderr"
        events 'child build' 'made run directory' 'child holder' 'exec runner'
        if [ "$class" = timeout ]; then
            outside_run "$c/$tag.live"
        else
            outside_run
        fi
    done

    # Repeat an unchanged failure: a hit or a change to the key fails this case.
    request repeat-failure corpus-systemtest:failing-assertion
    check_corpus_refs failing-assertion failing-assertion failure
    cmp "$c/failing-assertion.runs" "$c/$tag.runs"
    cmp "$c/failing-assertion.err" "$c/$tag.err"
    outside_run
    request after-failure corpus-systemtest:passes corpus-systemtest:failing-assertion
    expect_status 1
    runs 'failure corpus-systemtest:failing-assertion failing-assertion' 'hit corpus-systemtest:passes passes'
    cmp "$c/failing-assertion.err" "$c/$tag.err"
    diff -r "$c/passes.output/corpus-systemtest/passes" "$output/corpus-systemtest/passes"
    events 'child build' 'made run directory' 'child holder' 'exec runner'
    outside_run

    traced=live
    for ending in crashed-environment crashed-first killed-runner; do
        name=$ending
        if [ "$ending" = crashed-first ]; then name=crashed-environment; fi
        start_request "$ending" "corpus-systemtest:$name"
        wait_live
        test_name=wait-for-release
        case "$ending" in
            crashed-environment) role=helper; loss="the command's helper was killed by signal 9" ;;
            crashed-first) role=first; loss="the command's first process was killed by signal 9" ;;
            killed-runner) role=runner ;;
        esac
        if [ "$role" = runner ]; then
            reason='the program was killed by signal 9 without a statement'
        else
            reason="environment box#1 was lost: $loss"
        fi
        kill_live "$role"
        await_request
        check_corpus_refs "$name" "$test_name" infrastructure-error
        diagnostic "error test corpus-systemtest:$name $test_name: $reason"
        if [ "$role" = runner ]; then report "$result" unfinished; else report "$result"; fi
        # Compare the complete event list, including the pending operation;
        # its argument vector is fixed by the fixture.
        op=$(grep '^operation 2 run "box" 1 ' "$c/$tag.events-read")
        start="start \"corpus-systemtest:$name\" \"corpus.cases\" \"$test_name\" \"process\""
        if [ "$role" != runner ]; then
            result_files "$result" stdout stderr statement report environment-box.stdout environment-box.stderr
            statement "$result" infrastructure-error "$reason"
            report_exact "$start" called 'operation 1 start "box"' 'done 1 started 1' "$op" 'done 2 lost' \
                "lost \"box\" 1 \"$loss\"" 'end infrastructure-error'
        else
            result_files "$result" stdout stderr report environment-box.stdout environment-box.stderr
            report_exact "$start" called 'operation 1 start "box"' 'done 1 started 1' "$op"
            cmp "$c/$tag.live-report" "$result/report"
        fi
        cmp "$result/environment-box.stdout" "$c/gate.stdout"
        cmp "$result/environment-box.stderr" "$c/gate.stderr"
        empty "$result/stdout"
        empty "$result/stderr"
        outside_run "$c/$tag.live"
    done

    traced=yes
    sed 's/ present$/ absent/' "$c/config.valid" > "$configuration"
    request refused-capability corpus-systemtest:refused-capability
    check_corpus_refs refused-capability wait-for-release unavailable
    diagnostic 'error test corpus-systemtest:refused-capability wait-for-release: host capability unprivileged-namespaces is stated absent'
    result_files "$result"
    events 'child build'
    outside_run
}

case_cleanup() {
    setup cleanup
    trap stop_case_children EXIT
    # Warm the runner before tracing an active run with write tracing.
    request prewarm corpus-systemtest:passes
    expect_status 0
    traced=live
    observe mounts "$suite" > "$c/before.mounts"
    start_request command-killed corpus-systemtest:interrupted-command
    wait_live
    printf 'first invocation only\n' > "$private/run/left-by-first"
    find "$private/run" -printf '%y %m %P\n' | sort > "$c/$tag.live-files"
    kill_live cli
    if ! observe await-ended "$c/$tag.live" "$c/$tag.trigger" > "$c/$tag.ended" 2>&1; then
        cat "$c/$tag.ended" >&2
        die "$tag: snapshot survived the command kill"
    fi
    test "$(wc -l < "$c/$tag.ended")" -eq 1
    observe mounts "$suite" > "$c/$tag.mounts"
    cmp "$c/before.mounts" "$c/$tag.mounts"
    await_request
    expect_status 137
    runs
    test -d "$private/run"
    test -f "$private/run/$gate/ready"
    absent "$output/corpus-systemtest"
    find "$private/run" -printf '%y %m %P\n' | sort > "$c/$tag.stale-files"
    cmp "$c/$tag.live-files" "$c/$tag.stale-files"
    release_snapshot
    # Only now let recovery remove the stale directory.
    start_request recovered corpus-systemtest:interrupted-command
    wait_live "$c/command-killed.supervision"
    absent "$private/run/left-by-first"
    if cmp -s "$c/command-killed.supervision" "$c/$tag.supervision"; then
        die 'recovery reused the killed run directory'
    fi
    observe ended "$c/command-killed.live" > "$c/$tag.old-processes"
    empty "$c/$tag.old-processes"
    release_gate
    await_request
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:interrupted-command wait-for-release'
    result=$output/corpus-systemtest/interrupted-command/wait-for-release
    statement "$result" pass
    printf 'gate stdout\nreleased\n' > "$c/released.stdout"
    cmp "$c/released.stdout" "$result/environment-box.stdout"
    outside_run "$c/recovered.live"

    start_request supervisor-killed corpus-systemtest:interrupted-supervisor
    wait_live
    kill_live supervisor
    await_request
    expect_status 1
    runs 'infrastructure-error corpus-systemtest:interrupted-supervisor wait-for-release'
    diagnostic 'error test corpus-systemtest:interrupted-supervisor wait-for-release: supervisor: was killed by signal 9'
    result=$output/corpus-systemtest/interrupted-supervisor/wait-for-release
    absent "$result/statement"
    report "$result" unfinished
    grep -q '^operation 2 run "box" 1 ' "$c/$tag.events-read"
    if grep -Eq '^(done 2|end) ' "$c/$tag.events-read"; then die "$tag: interrupted report completed"; fi
    outside_run "$c/$tag.live"

    start_request runner-memory corpus-systemtest:exhausted-runner
    wait_live
    release_gate
    await_request
    expect_status 1
    runs 'infrastructure-error corpus-systemtest:exhausted-runner exhaust-memory'
    result=$output/corpus-systemtest/exhausted-runner/exhaust-memory
    report "$result" unfinished
    grep -Fxq 'log "allocating"' "$c/$tag.events-read"
    if grep -Eq '^(limit|soft-deadline|returned)( |$)' "$c/$tag.events-read"; then
        die 'the scenario did not reach the process memory bound'
    fi
    if [ -f "$result/statement" ]; then
        grep -Eq '^defect "Out of memory|^defect "Out_of_memory' "$c/$tag.events-read"
        grep -Fxq 'end infrastructure-error' "$c/$tag.events-read"
    else
        grep -Eq '^error test .*the program (was killed by signal [0-9]+|exited with status [0-9]+) without a statement$' \
            "$c/$tag.err"
    fi
    outside_run "$c/$tag.live"
}

# The proxy is only used where deliberately interposing after planning is
# essential. All builds go to the supplied engine; the proxy records exactly
# what it was given before making any change.
make_proxy() {
    wrapper=$c/$1
    {
        printf '#!%s\n' "$perl"
        cat "$here/proxy.pl"
    } > "$wrapper"
    chmod 0755 "$wrapper"
    printf '%s\n' "$engine" > "$wrapper.engine"
}
case_host_paths() {
    setup host-paths
    trap stop_case_children EXIT
    mkdir "$c/hidden dir" "$c/bound" "$c/over-bound"
    printf 'visible on the host\n' > "$c/hidden dir/sentinel"
    printf 'visible on the host\n' > "$c/hidden-file"
    ln -s "$c/hidden dir" "$c/directory-link"
    ln -s "$c/hidden-file" "$c/file-link"
    ln -s "$c/missing" "$c/dangling-link"
    ln -s "$private" "$c/work-link"
    work_path=$c/work-link
    for path in "$c/file-link" "$c/hidden-file" "$c/dangling-link" "$c/directory-link" \
                "$c/hidden-file/not-a-directory" "$c/missing"; do
        printf 'hidden-path %s\n' "$path" >> "$configuration"
    done
    places resolved
    cat > "$project/host-input" <<EOF
dir $c/directory-link
dir $c/hidden dir
file $c/file-link
file $c/hidden-file
missing-target $c/dangling-link
absent $c/missing
dir $ws
dir $store
dir $index
dir $passes
dir $scratch
dir $output
dir $c/traces
dir $toolchains
absent $private/requests
absent $private/run/in
EOF
    request prewarm corpus-systemtest:passes
    expect_status 0
    printf 'visible on the host\n' > "$c/traces/sentinel"
    for path in "$ws" "$store" "$index" "$passes" "$scratch" "$c/traces" "$toolchains"; do
        test -n "$(find "$path" -mindepth 1 -maxdepth 1 -print -quit)" ||
            die "host path must be populated for the probe: $path"
    done
    traced=live
    start_request resolved corpus-systemtest:host-paths
    wait_live
    printf 'visible on the host\n' > "$output/sentinel"
    {
        printf 'test-host-paths 1\n'
        printf '%s\n' "$ws" "$store" "$index" "$passes" "$scratch" "$private" \
            "$output" "$c/traces" "$toolchains" "$c/hidden dir" "$c/hidden-file" |
            sort -u | while IFS= read -r path; do printf '%s\000' "$path"; done
    } > "$c/$tag.expected-host-paths"
    cmp "$c/$tag.expected-host-paths" "$private/run/in/host-paths"
    # The engine report is under the resolved --work, too.
    test -f "$private/requests/corpus-systemtest.report"
    release_gate
    await_request
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:host-paths wait-for-release'
    rm "$output/sentinel"
    outside_run "$c/$tag.live"
    absent "$c/hidden dir/unexpected-write"
    cmp "$c/hidden dir/sentinel" "$c/hidden-file"

    traced=yes
    cp "$c/config.valid" "$configuration"
    ln -s / "$c/root-link"
    printf 'hidden-path %s\n' "$c/root-link" >> "$configuration"
    request hidden-root corpus-systemtest:passes
    expect_status 2
    diagnostic "error config $configuration: hidden path $c/root-link leads to /"
    runs
    events 'child build'
    outside_run

    # Only the test command sees /t. The real builder receives a trace file
    # under WORK and neither the harness nor the builder can write to /t.
    cp "$c/config.valid" "$configuration"
    make_proxy trace-proxy
    builder=$wrapper
    printf '%s\n' "$c/traces/proxy" > "$wrapper.trace"
    replace_option=trace replace_value=/t
    request trace-root corpus-systemtest:passes
    expect_status 2
    diagnostic 'error usage --trace /t lies in /'
    runs
    events 'child build'
    outside_run
    builder=$engine replace_option=

    for size in 1048576 1048577; do
        if [ "$size" -eq 1048576 ]; then tag=bound; else tag=over-bound; fi
        cp "$c/config.valid" "$configuration"
        observe host-bound "$c/$tag" "$size" "$ws" "$store" "$index" "$passes" "$scratch" \
            "$private" "$c/$tag.output" "$c/traces" "$toolchains" >> "$configuration"
        request "$tag" corpus-systemtest:passes
        if [ "$size" -eq 1048576 ]; then
            expect_status 0
            empty "$c/$tag.err"
            runs 'hit corpus-systemtest:passes passes'
        else
            expect_status 2
            diagnostic "error config $configuration: the host paths are longer than 1048576 bytes"
            runs
        fi
        events 'child build'
        outside_run
    done

    cp "$c/config.valid" "$configuration"
    printf 'hidden-path /proc\n' >> "$configuration"
    request proc-hidden corpus-systemtest:reuse-control
    expect_status 1
    runs 'infrastructure-error corpus-systemtest:reuse-control zeta' \
         'infrastructure-error corpus-systemtest:reuse-control alpha'
    reason='before the test: backend process: hidden path /proc is under /proc'
    diagnostic "error test corpus-systemtest:reuse-control zeta: $reason" \
               "error test corpus-systemtest:reuse-control alpha: $reason"
    for test_name in zeta alpha; do
        result=$output/corpus-systemtest/reuse-control/$test_name
        statement "$result" infrastructure-error "$reason"
        report "$result"
        report_exact "start \"corpus-systemtest:reuse-control\" \"corpus.reuse\" \"$test_name\" \"process\"" \
            'refused "backend process: hidden path /proc is under /proc"' 'end infrastructure-error'
    done
    outside_run
}

reuse_request() {
    stage=$1
    artifact=$2 control=$3 helper=$4 candidate=$5
    request "$stage" corpus-systemtest:reuse-package corpus-systemtest:reuse-helper \
        corpus-systemtest:reuse-control corpus-systemtest:reuse-artifact
    expect_status 0
    empty "$c/$tag.err"
    runs "$artifact corpus-systemtest:reuse-artifact check-artifact" \
         "$control corpus-systemtest:reuse-control zeta" \
         "$control corpus-systemtest:reuse-control alpha" \
         "$helper corpus-systemtest:reuse-helper check-helper" \
         "$candidate corpus-systemtest:reuse-package check-package"
    outside_run
}
changes() {
    earlier=$1; shift
    paste "$c/$earlier.runs" "$c/$tag.runs" |
        awk '$4 != $8 {print $2 " " $3}' > "$c/$tag.changed"
    : > "$c/$tag.expected-changes"
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$@" > "$c/$tag.expected-changes"
    fi
    diff -u "$c/$tag.expected-changes" "$c/$tag.changed"
}
key_for() {
    awk -v label="corpus-systemtest:$2" '$2 == label {print $4}' "$c/$1.runs"
}
blob_for() {
    digest=$("$cas" hash-blob < "$1")
    hex=${digest#b3:}
    printf '%s/objects/blob/%.2s/%s\n' "$store" "$hex" "$digest"
}
entry_for() { printf '%s/entries/%.2s/%s\n' "$passes" "$1" "$1"; }
case_reuse() {
    setup reuse
    # This case changes and removes objects. Use independent copies,
    # with no hard links back to the shared suite store or action index.
    cp -a --reflink=auto "$store" "$c/reuse-store"
    store=$c/reuse-store
    if [ -d "$index" ]; then cp -a --reflink=auto "$index" "$c/reuse-index"; fi
    index=$c/reuse-index
    reuse_request first pass pass pass pass
    traced=yes
    reuse_request same hit hit hit hit
    events 'child build' 'child package'
    no_actions
    changes first
    diff -r "$c/first.output" "$output"
    traced=no

    printf '\n; same declarations\n' >> "$project/test.sexp"
    reuse_request comment hit hit hit hit
    no_actions
    changes same

    sed -i 's/before edit/after edit/' "$project/tests/modules/helper.sexp"
    reuse_request helper hit hit pass hit
    no_actions
    changes comment 'corpus-systemtest:reuse-helper check-helper'
    report "$output/corpus-systemtest/reuse-helper/check-helper"
    grep -Fxq 'log "after edit"' "$c/$tag.events-read"

    # Change the expansion of step while retaining its return value and events.
    sed -i 's/`(let\* \[~the-log ~log/`(let* [~the-log (do ~log)/' "$ws/system/test-runner/modules/scenario.sexp"
    grep -Fq '[~the-log (do ~log)' "$ws/system/test-runner/modules/scenario.sexp"
    reuse_request macro pass hit pass pass
    no_actions
    changes helper 'corpus-systemtest:reuse-artifact check-artifact' \
        'corpus-systemtest:reuse-helper check-helper' 'corpus-systemtest:reuse-package check-package'

    printf '\n; core byte changed\n' >> "$ws/foundation/sexp-lang/modules/core.sexp"
    reuse_request core pass pass pass pass
    no_actions
    changes macro 'corpus-systemtest:reuse-artifact check-artifact' \
        'corpus-systemtest:reuse-control zeta' 'corpus-systemtest:reuse-control alpha' \
        'corpus-systemtest:reuse-helper check-helper' 'corpus-systemtest:reuse-package check-package'

    sed -i 's/(defscenario reuse-control (assoc reuse :tests/(defscenario reuse-control (assoc reuse :grace-ms 6000 :tests/' "$project/test.sexp"
    reuse_request field hit pass hit hit
    no_actions
    changes core 'corpus-systemtest:reuse-control zeta' 'corpus-systemtest:reuse-control alpha'

    sed -i 's/:grace-ms 6000 :tests/:grace-ms 6000 :runner-memory-bytes 268435456 :tests/' "$project/test.sexp"
    reuse_request memory-field hit pass hit hit
    no_actions
    changes field 'corpus-systemtest:reuse-control zeta' 'corpus-systemtest:reuse-control alpha'

    printf 'fixture B\n' > "$project/sample"
    reuse_request artifact pass hit hit hit
    no_actions
    changes memory-field 'corpus-systemtest:reuse-artifact check-artifact'
    report "$output/corpus-systemtest/reuse-artifact/check-artifact"
    grep -Fxq 'log "fixture B\n"' "$c/$tag.events-read"

    sed -i 's/"fixture A"/"fixture B"/' "$project/probe.ml"
    reuse_request package hit hit hit pass
    grep -q '^executed corpus-systemtest:probe ' "$c/$tag.out"
    changes artifact 'corpus-systemtest:reuse-package check-package'
    report "$output/corpus-systemtest/reuse-package/check-package"
    grep -Fxq 'log "fixture B\n"' "$c/$tag.events-read"

    build_target probe-before corpus-systemtest:probe
    sed -i 's/(\* A \*)/(* B *)/' "$project/probe.ml"
    reuse_request identical hit hit hit hit
    grep -q '^executed corpus-systemtest:probe ' "$c/$tag.out"
    changes package
    build_target probe-after corpus-systemtest:probe
    diff -r "$c/probe-before.build" "$c/probe-after.build"

    printf '\nlet acceptance_reuse_marker = Sys.opaque_identity "acceptance runner edit"\n' >> \
        "$ws/system/test-cli/src/runner.ml"
    reuse_request runner pass pass pass pass
    grep -q '^executed test-cli:runner link ' "$c/$tag.out"
    changes identical 'corpus-systemtest:reuse-artifact check-artifact' \
        'corpus-systemtest:reuse-control zeta' 'corpus-systemtest:reuse-control alpha' \
        'corpus-systemtest:reuse-helper check-helper' 'corpus-systemtest:reuse-package check-package'

    private=$c/moved-work work_path=$c/moved-work
    mkdir "$private" "$c/another-hidden"
    printf 'hidden-path %s\n' "$c/another-hidden" >> "$configuration"
    reuse_request moved hit hit hit hit
    no_actions
    changes runner
    diff -r "$c/runner.output" "$output"

    key=$(key_for moved reuse-helper)
    entry=$(entry_for "$key")
    test -f "$entry"
    rm "$entry"
    reuse_request entry-removed hit hit pass hit
    changes moved
    test -f "$entry"

    blob=$(blob_for "$output/corpus-systemtest/reuse-helper/check-helper/report")
    test -f "$blob"
    rm "$blob"
    reuse_request blob-removed hit hit pass hit
    changes entry-removed
    test -f "$(blob_for "$output/corpus-systemtest/reuse-helper/check-helper/report")"

    printf 'HTST\002\001' > "$entry"
    request cut-entry corpus-systemtest:reuse-helper
    expect_status 1
    runs
    diagnostic "error pass-index-corrupt $entry: truncated"
    outside_run

    mv "$passes" "$c/evicted-index"
    reuse_request index-removed pass pass pass pass
    changes blob-removed
}

case_materialization() {
    setup materialization
    trap stop_case_children EXIT
    cp -a --reflink=auto "$store" "$c/private-store"
    store=$c/private-store
    if [ -d "$index" ]; then cp -a --reflink=auto "$index" "$c/private-index"; fi
    index=$c/private-index
    make_proxy interposed-builder
    builder=$wrapper
    build_target build-reference test-cli:runner corpus-systemtest:data

    printf '%s\n' "$project/tests/modules/helper.sexp" 'before edit' 'changed while building' \
        > "$wrapper.replace-source"
    request stale-source corpus-systemtest:reuse-helper
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:reuse-helper check-helper'
    report "$output/corpus-systemtest/reuse-helper/check-helper"
    grep -Fxq 'log "before edit"' "$c/$tag.events-read"
    grep -Fq 'changed while building' "$project/tests/modules/helper.sexp"
    cat > "$c/expected-engine-args" <<EOF
artifacts
--config
$c/build-config
--workspace
$ws
--store
$store
--index
$index
--scratch
$scratch
--trace
$trace
--consumer
corpus-systemtest
--emit
$private/requests/corpus-systemtest.report
test-cli:runner
environment:
stdin: /dev/null
EOF
    cmp "$c/expected-engine-args" "$wrapper.args"
    outside_run
    rm "$wrapper.replace-source"
    builder=$engine
    request new-source corpus-systemtest:reuse-helper
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:reuse-helper check-helper'
    changes stale-source 'corpus-systemtest:reuse-helper check-helper'
    report "$output/corpus-systemtest/reuse-helper/check-helper"
    grep -Fxq 'log "changed while building"' "$c/$tag.events-read"

    for edit in remove corrupt; do
        builder=$wrapper
        blob=$(blob_for "$project/sample")
        printf '%s\n' "$edit" "$blob" > "$wrapper.object"
        request "artifact-$edit" corpus-systemtest:reuse-artifact
        expect_status 1
        runs
        absent "$output/corpus-systemtest"
        outside_run
        ref=$(printf 'blob,%s,%s' "$(wc -c < "$project/sample")" "$("$cas" hash-blob < "$project/sample")")
        case "$edit" in
            remove)
                awk -v ref="$ref" 'NR == 1 && /^error store / && substr($0, length($0) - length(ref) - 7) == "missing " ref {ok=1}
                    END { exit !(NR == 1 && ok) }' "$c/$tag.err"
                absent "$blob" ;;
            corrupt)
                awk -v ref="$ref" 'NR == 1 && /^error store-corrupt / && substr($0, length($0) - length(ref) - 7) == "corrupt " ref {ok=1}
                    END { exit !(NR == 1 && ok) }' "$c/$tag.err"
                rm "$blob" ;;
        esac
        rm "$wrapper.object"
        # Re-export the source with the real engine; validate the fault
        # fixture was repaired before proceeding to the next fault.
        builder=$engine
        build_target "restored-$edit" corpus-systemtest:data
        test -f "$blob"
    done

    mkdir "$c/oracle-work"
    env -i "$package" candidate --config "$c/package-config" --workspace "$ws" \
        --revision "$revision" --platform x86_64-unknown-linux-gnu --hlab-build "$engine" \
        --build-config "$c/build-config" --store "$store" --index "$index" --scratch "$scratch" \
        --trace "$c/traces/oracle" --work "$c/oracle-work" corpus-systemtest:hlab-probe \
        > "$c/oracle.candidate" 2> "$c/oracle.err"
    empty "$c/oracle.err"
    candidate=$(awk '$1 == "candidate" && NF == 2 { print $2; count++ } END { exit !(count == 1) }' "$c/oracle.candidate")
    env -i "$package" install --store "$store" --candidate "$candidate" --root "$c/oracle-root" \
        > "$c/oracle.install" 2> "$c/oracle.install.err"
    empty "$c/oracle.install.err"

    traced=live
    start_request live-inputs corpus-systemtest:installed-root
    wait_live
    inputs=$private/run/in
    snapshot_tree "$c/build-reference.build/test-cli/runner" > "$c/runner.expected"
    snapshot_tree "$inputs/runner" > "$c/runner.actual"
    cmp "$c/runner.expected" "$c/runner.actual"
    snapshot_tree "$c/oracle-root" > "$c/root.expected"
    snapshot_tree "$inputs/environments/box" > "$c/root.actual"
    cmp "$c/root.expected" "$c/root.actual"
    for pair in corpus/cases sexp-lang/core sexp-lang/test test/scenario; do
        case "$pair" in
            corpus/cases) src=$project/tests/modules/cases.sexp ;;
            sexp-lang/*) src=$ws/foundation/sexp-lang/modules/${pair#*/}.sexp ;;
            test/scenario) src=$ws/system/test-runner/modules/scenario.sexp ;;
        esac
        cmp "$src" "$inputs/modules/$pair.sexp"
    done
    cat > "$c/declaration.expected" <<'EOF'
{:backend "process" :environments ["box"] :grace-ms 5000 :limits {:depth 10000 :memory-bytes 134217728 :processor-ms 60000} :namespace "corpus.cases" :scenario "corpus-systemtest:installed-root" :soft-deadline-ms 30000 :test "wait-for-release"}
EOF
    cmp "$c/declaration.expected" "$inputs/declaration.sexp"
    find "$inputs" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort > "$c/inputs.top"
    printf '%s\n' declaration.sexp environments host-paths modules runner > "$c/inputs.expected"
    cmp "$c/inputs.expected" "$c/inputs.top"
    release_gate
    await_request
    expect_status 0
    empty "$c/$tag.err"
    runs 'pass corpus-systemtest:installed-root wait-for-release'
    outside_run "$c/$tag.live"
    # The package manager seals this flat oracle root. Its original modes
    # were already compared above; make the directory removable by the suite.
    chmod u+w "$c/oracle-root"
}

case_output_copy() {
    setup output-copy
    make_proxy output-builder
    builder=$wrapper
    # A test program may state more than 4096 bytes. The engine classifies
    # from the bounded read, but the command must copy the complete file.
    perl -e 'print "test-statement 1\nclass failure\nreason ", "x" x 6000, "\n"' > "$c/statement.bytes"
    {
        printf '#!/bin/sh\n'
        printf '%s\n' "printf 'synthetic stdout\\n'" "printf 'synthetic stderr\\n' >&2"
        printf '%s\n' "printf 'synthetic report\\n' > ../out/report"
        printf '%s\n' "printf 'unlisted result\\n' > ../out/unlisted"
        printf '%s\n' "printf '%s\\n' 'test-statement 1' 'class failure' > ../out/statement"
        printf "printf '%%s\\\\n' '%s' >> ../out/statement\n" "$(tail -n 1 "$c/statement.bytes")"
        printf 'exit 1\n'
    } > "$c/program"
    reference=$("$cas" put-blob "$store" "$c/program")
    printf '%s\n' test-cli:runner test-runner "$reference" > "$wrapper.artifact"
    request long-statement corpus-systemtest:passes
    expect_status 1
    runs 'infrastructure-error corpus-systemtest:passes passes'
    diagnostic 'error test corpus-systemtest:passes passes: the program exited with status 1 with a malformed statement: longer than 4096 bytes'
    result=$output/corpus-systemtest/passes/passes
    result_files "$result" stdout stderr statement report
    cmp "$c/statement.bytes" "$result/statement"
    for path in stdout stderr report; do
        printf 'synthetic %s\n' "$path" > "$c/$path.bytes"
        cmp "$c/$path.bytes" "$result/$path"
    done
    outside_run
    test "$(find "$passes" -type f -printf '%P\n')" = format
}

reported_exit() {
    awk -v env="\"$1\"" -v exit_code="$2" '
        $1 == "operation" && $3 == "run" && $4 == env { ordinal = $2; ended = 0 }
        $1 == "done" && ordinal != "" && $2 == ordinal &&
            $3 == "exited" && $4 == exit_code { ended++ }
        END { exit !(ended == 1) }
    ' "$c/$tag.events-read"
}
init_traces() {
    awk -v wanted="$1" -v missing="$2" '
        index($0, "calling init: ") && index($0, "/moved bundle :;/" wanted) { seen++ }
        missing != "" && index($0, "calling init: ") && index($0, "/moved bundle :;/" missing) { wrong++ }
        END { exit !(seen && !wrong) }
    ' "$result/environment-moved.stderr"
}
distribution_runs() {
    runs "$1 build-systemtest:distribution distribution" \
         'pass build-systemtest:distribution distribution-builds'
    result=$output/build-systemtest/distribution/distribution
    outside_run
}
case_distribution() {
    setup distribution
    show_toolchains
    request_timeout_ms=240000
    request original build-systemtest:distribution
    expect_status 0
    empty "$c/$tag.err"
    distribution_runs pass
    statement "$result" pass
    result_files "$result" stdout stderr statement report environment-moved.stdout \
        environment-moved.stderr environment-incomplete.stdout environment-incomplete.stderr \
        environment-builds.stdout environment-builds.stderr
    report "$result"
    observe streams "$c/$tag.events-read" "$result" moved "$c/$tag.moved"
    awk '$2 != 1 || $3 != 0 {bad = 1} END {exit !(NR == 3 && !bad)}' "$c/$tag.moved.runs"
    cat > "$c/bundle-listing.stdout" <<'EOF'
ld-linux-x86-64.so.2 file executable
libc.so.6 file plain
libm.so.6 file plain
witness file executable
witness-real file plain
EOF
    diff -u "$c/bundle-listing.stdout" "$c/$tag.moved.1"
    case "$(cat "$c/$tag.moved.2")" in /*) ;; *) die 'expected an absolute environment root' ;; esac
    reported_exit incomplete 1
    cat > "$c/witness.stdout" <<'EOF'
argv0: moved bundle :;/witness
argument 1: "two words"
argument 2: ""
EOF
    cmp "$c/witness.stdout" "$c/$tag.moved.3"
    empty "$result/environment-incomplete.stdout"
    printf '%s\n' 'bundle/witness: missing distribution file: libm.so.6' > "$c/missing.stderr"
    cmp "$c/missing.stderr" "$result/environment-incomplete.stderr"
    init_traces libc.so.6 ''
    init_traces libm.so.6 ''

    source=$ws/system/build-systemtest/tests/modules/distribution.sexp
    cp "$source" "$c/distribution.original"
    for fault in extra-bundle-file moved-status argv0 first-argument empty-argument absolute-root transfer \
                 libc-init libm-init missing-status missing-stdout missing-diagnostic; do
        definition=moved-command
        message='the moved witness prints its original path and arguments'
        case "$fault" in
            extra-bundle-file)
                definition=bundle-listing-command
                message='the moved bundle has exactly the five files with their expected executable flags'
                set -- ;;
            moved-status)
                message='the moved witness exits with status 0'
                set -- /bin/sh -c 'LD_DEBUG=libs "moved bundle :;/witness" "two words" ""; exit 7' ;;
            argv0)
                set -- /bin/sh -c '
                    LD_DEBUG=libs "moved bundle :;/witness" "two words" "" > witness.stdout || exit
                    { IFS= read -r line; printf "%s\n" "argv0: wrong"
                      while IFS= read -r line; do printf "%s\n" "$line"; done; } < witness.stdout
                ' ;;
            first-argument) set -- 'moved bundle :;/witness' wrong '' ;;
            empty-argument) set -- 'moved bundle :;/witness' 'two words' ;;
            absolute-root)
                definition=root
                message='the environment root is absolute'
                set -- ;;
            transfer)
                message='the loader transferred control to the witness'
                set -- /bin/sh -c '
                    LD_DEBUG=libs "moved bundle :;/witness" "two words" "" 2> loader.stderr || exit
                    while IFS= read -r line; do
                        case "$line" in
                            *"transferring control: moved bundle :;/witness") ;;
                            *) printf "%s\n" "$line" >&2 ;;
                        esac
                    done < loader.stderr
                ' ;;
            libc-init|libm-init)
                library=${fault%-init}
                message="$library.so.6 is initialized only from the moved bundle"
                set -- 'moved bundle :;/ld-linux-x86-64.so.2' --inhibit-cache --glibc-hwcaps-mask '' \
                    --argv0 'moved bundle :;/witness' --library-path "apart-${library#lib}:\$ORIGIN" \
                    'moved bundle :;/witness-real' 'two words' '' ;;
            missing-status)
                definition=incomplete-command
                message='the incomplete launcher exits with status 1'
                set -- /bin/sh -c 'bundle/witness; exit 0' ;;
            missing-stdout)
                definition=incomplete-command
                message='the incomplete launcher writes no standard output'
                set -- /bin/sh -c 'printf "%s\n" "unexpected stdout"; exec bundle/witness' ;;
            missing-diagnostic)
                definition=incomplete-command
                message='the incomplete launcher names the missing library'
                set -- /bin/sh -c 'printf "%s\n" "wrong diagnostic" >&2; exit 1' ;;
        esac
        observe scenario-fault "$c/distribution.original" "$definition" "$@" > "$source"
        request "$fault" build-systemtest:distribution
        expect_status 1
        distribution_runs failure
        report "$result"
        observe assertion "$c/$tag.events-read" "$source" "$message"
    done
}

passed=0
failed=0
for selection do
    name=$(printf '%s\n' "$selection" | tr '-' '_')
    # Do not place the case in an if condition: that suppresses set -e
    # inside functions on POSIX shells and lets failed setup pass.
    set +e
    (set -eu; "case_$name") > "$suite/$selection.log" 2>&1
    status=$?
    set -e
    if [ "$status" -eq 0 ]; then
        printf 'PASS %s\n' "$selection"
        passed=$((passed + 1))
    else
        printf 'FAIL %s (status %s; %s/%s.log)\n' "$selection" "$status" "$suite" "$selection"
        tail -n 20 "$suite/$selection.log" >&2
        failed=$((failed + 1))
    fi
done
printf '%s passed, %s failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'Evidence: %s\n' "$suite"
    exit 1
fi
rm -rf -- "$suite"
if ! rmdir -- "$work"; then
    die "suite removed; WORK remains because it could not be removed: $work"
fi
