#!/bin/sh
# Check the library test host through the declared lang-walk target.
set -eu
LC_ALL=C
export LC_ALL

usage() { echo "usage: lang-host-parameters.sh ENGINE CONFIG WORK" >&2; exit 2; }
[ "$#" -eq 3 ] || usage
case "$1" in /*) ;; *) usage ;; esac
engine=$1
[ -f "$engine" ] && [ -x "$engine" ] || usage
config=$(realpath -e -- "$2") || usage
[ -f "$config" ] || usage
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
repo=$(git -C "$here" rev-parse --show-toplevel)
base=$(realpath -m -- "$3")
case "$base/" in "$repo/"*) echo "WORK must be outside the checkout" >&2; exit 2 ;; esac

umask 077
mkdir -p "$base"
work=$(mktemp -d "$base/lang-host-parameters.XXXXXXXX")
mkdir "$work/traces"
git -C "$repo" archive HEAD > "$work/workspace.tar"
if ! env -i "$engine" store-create --store "$work/store" --layout-version 1 --algorithm b3 --encoding none; then
    printf 'FAIL: could not create the store in %s\n' "$work" >&2
    exit 1
fi

target=sexp-lang:lang-walk
source=tests/modules/walk-test.sexp
namespace=sexp-lang.walk-test
failed=0

run_case() {
    name=$1
    case_dir=$work/$name
    mkdir -p "$case_dir/ws"
    tar -xf "$work/workspace.tar" -C "$case_dir/ws"
    cat > "$case_dir/ws/foundation/sexp-lang/$source"
    status=0
    env -i "$engine" build --config "$config" --workspace "$case_dir/ws" --store "$work/store" \
        --index "$work/index" --scratch "$work/scratch" --trace "$work/traces/$name" \
        --out "$case_dir/out" "$target" > "$case_dir/build.stdout" 2> "$case_dir/build.stderr" \
        || status=$?
    report=$case_dir/report
    comparison=$case_dir/comparison
    capture=$case_dir/out/sexp-lang/lang-walk
    # A failed run leaves its captures in scratch until the next action replaces the tree.
    # Copy the host's streams before the next build reuses this scratch.
    if [ "$status" -eq 1 ] && grep -Fq "failed $target run " "$case_dir/build.stdout"; then
        capture=$work/scratch/action/out
    fi
    if [ -f "$capture/stdout" ]; then
        cp "$capture/stdout" "$report"
    else
        : > "$report"
    fi
    if [ -f "$capture/stderr" ]; then
        cp "$capture/stderr" "$case_dir/host.stderr"
    fi
    # The report format names the trace lines but does not specify their indentation.
    sed -E 's/^[[:blank:]]+(in |expanding )/\1/' "$report" > "$comparison"
}

pass() { printf 'PASS: %s\n' "$name"; }

fail() {
    printf 'FAIL: %s (build exit %s): %s\n' "$name" "$status" "$1" >&2
    cat "$case_dir/build.stderr" "$report" >&2
    failed=1
}

check_report() {
    expected_status=$1
    expected=$case_dir/expected
    cat > "$expected"
    if [ "$status" -ne "$expected_status" ]; then
        fail "expected build exit $expected_status"
    elif [ "$expected_status" -eq 1 ] \
        && ! grep -Eq "^error execution $target: exited with status 1(\\\\n|$)" "$case_dir/build.stderr"; then
        fail 'expected the test host to exit with status 1'
    elif [ ! -f "$case_dir/host.stderr" ] || [ -s "$case_dir/host.stderr" ]; then
        fail 'expected an empty host stderr capture'
    elif ! cmp -s "$expected" "$comparison"; then
        fail 'expected the complete host report to match'
    else
        pass
    fi
}

run_case pure <<'EOF'
(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is]]))

(deftest first-test [] (is true))
(deftest second-test [] (is true))
EOF
check_report 0 <<EOF
PASS $namespace (2 tests)
1 namespaces, 2 tests, 0 failures
EOF

run_case parameters <<'EOF'
(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is]]))

(deftest before [] (is true))

(deftest needs-host [host log]
  (throw (ex-info "parameterized body was called" {})))

(deftest after []
  (is false "later test ran"))
EOF
check_report 1 <<EOF
FAIL $namespace/needs-host: the test has parameters, which this host does not hand: [host log] at $source:6:10
FAIL $namespace/after: assertion failed: false — later test ran at $source:10:3
expanding is ($source:10:3)
expanding deftest ($source:9:1)
in after
1 namespaces, 3 tests, 2 failures
EOF

run_case one-parameter <<'EOF'
(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest]]))

(deftest x [a])
EOF
check_report 1 <<EOF
FAIL $namespace/x: the test has parameters, which this host does not hand: [a] at $source:4:10
1 namespaces, 1 tests, 1 failures
EOF

run_case first-arglist <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists '([a] [])} x (fn* [] :passed))
EOF
check_report 1 <<EOF
FAIL $namespace/x: the test has parameters, which this host does not hand: [a] at $source:3:40
1 namespaces, 1 tests, 1 failures
EOF

run_case vector-arglists <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists '[[a]]} x (fn* [] :passed))
EOF
check_report 0 <<EOF
PASS $namespace (1 tests)
1 namespaces, 1 tests, 0 failures
EOF

run_case vector-arglists-call <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists '[[a]]} x
  (fn* []
    (throw (ex-info "vector-arglists body was called" {}))))
EOF
check_report 1 <<EOF
FAIL $namespace/x: vector-arglists body was called at $source:5:5
in fn
1 namespaces, 1 tests, 1 failures
EOF

run_case false-test-marker <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test false} ignored 42)
(def ^:test genuine (fn* [] :passed))
EOF
check_report 0 <<EOF
PASS $namespace (1 tests)
1 namespaces, 1 tests, 0 failures
EOF

run_case kernel-only <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^:test kernel-test (fn* [] :passed))
EOF
check_report 0 <<EOF
PASS $namespace (1 tests)
1 namespaces, 1 tests, 0 failures
EOF

# The same kernel-only shape with a failing body distinguishes invocation from counting.
run_case kernel-only-call <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^:test kernel-test
  (fn* []
    (throw (ex-info "kernel-only body was called" {}))))
EOF
check_report 1 <<EOF
FAIL $namespace/kernel-test: kernel-only body was called at $source:5:5
in fn
1 namespaces, 1 tests, 1 failures
EOF

run_case not-a-function <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists (quote ([host log]))} invalid 42)
EOF
# Only the generic non-function message is unspecified. Do not mask a parameter refusal.
sed -E '/: the test has parameters, which this host does not hand:/! {
    s/^(FAIL sexp-lang[.]walk-test\/invalid: ).+( at tests\/modules\/walk-test[.]sexp:3:51)$/\1MESSAGE\2/
}' "$report" > "$comparison"
check_report 1 <<EOF
FAIL $namespace/invalid: MESSAGE at $source:3:51
1 namespaces, 1 tests, 1 failures
EOF

if [ "$failed" -ne 0 ]; then
    printf 'Failure evidence: %s\n' "$work" >&2
    exit 1
fi
rm -rf -- "$work"
