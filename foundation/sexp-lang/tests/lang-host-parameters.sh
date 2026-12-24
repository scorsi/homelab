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
    capture=$case_dir/out/sexp-lang/lang-walk/stdout
    # A failed run leaves its captures in scratch until the next action replaces the tree.
    # Copy the host's stdout before the next build reuses this scratch.
    if build_failed; then
        capture=$work/scratch/action/out/stdout
    fi
    if [ -f "$capture" ]; then
        cp "$capture" "$report"
    else
        : > "$report"
    fi
}

pass() { printf 'PASS: %s\n' "$name"; }

fail() {
    printf 'FAIL: %s (build exit %s): %s\n' "$name" "$status" "$1" >&2
    cat "$case_dir/build.stderr" "$report" >&2
    failed=1
}

summary_is() { [ "$(tail -n 1 "$report")" = "$1" ]; }

check_pass() {
    count=$1
    if [ "$status" -eq 0 ] \
        && grep -Fxq "PASS $namespace ($count tests)" "$report" \
        && summary_is "1 namespaces, $count tests, 0 failures"; then
        pass
    else
        fail "expected a successful host report for $count tests"
    fi
}

build_failed() {
    [ "$status" -eq 1 ] \
        && grep -Fq "failed $target run " "$case_dir/build.stdout" \
        && grep -q '^error execution ' "$case_dir/build.stderr"
}

run_case pure <<'EOF'
(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is]]))

(deftest first-test [] (is true))
(deftest second-test [] (is true))
EOF
check_pass 2

run_case parameters <<'EOF'
(ns sexp-lang.walk-test
  (:require [sexp-lang.test :refer [deftest is]]))

(deftest before [] (is true))

(deftest needs-host [host log]
  (throw (ex-info "parameterized body was called" {})))

(deftest after []
  (is false "later test ran"))
EOF
parameters="FAIL $namespace/needs-host: the test has parameters, which this host does not hand: [host log] at $source:6:10"
later="FAIL $namespace/after: assertion failed: false — later test ran at $source:10:3"
if build_failed \
    && awk -v parameters="$parameters" -v later="$later" '
        $0 == parameters { refusals++ }
        $0 == later && previous == parameters { found = 1 }
        { previous = $0 }
        END { exit !(refusals == 1 && found) }
    ' "$report" \
    && ! grep -Fq 'parameterized body was called' "$report" \
    && summary_is '1 namespaces, 3 tests, 2 failures'; then
    pass
else
    fail 'expected the exact parameter refusal, immediately followed by the later assertion failure'
fi

run_case kernel-only <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^:test kernel-test (fn* [] :passed))
EOF
check_pass 1

# The same kernel-only shape with a failing body distinguishes invocation from counting.
run_case kernel-only-call <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^:test kernel-test
  (fn* []
    (throw (ex-info "kernel-only body was called" {}))))
EOF
if build_failed \
    && grep -Fxq "FAIL $namespace/kernel-test: kernel-only body was called at $source:5:5" \
        "$report" \
    && summary_is '1 namespaces, 1 tests, 1 failures'; then
    pass
else
    fail 'expected the kernel-only body to run and report its error'
fi

run_case not-a-function <<'EOF'
(ns sexp-lang.walk-test {:sexp-lang/core false})

(def ^{:test true :arglists (quote ([host log]))} invalid 42)
EOF
if build_failed \
    && grep -Eq '^FAIL sexp-lang[.]walk-test/invalid: .+ at tests/modules/walk-test[.]sexp:3:51$' "$report" \
    && ! grep -Fq 'the test has parameters, which this host does not hand:' "$report" \
    && summary_is '1 namespaces, 1 tests, 1 failures'; then
    pass
else
    fail 'expected the non-function failure to take precedence over the parameter refusal'
fi

if [ "$failed" -ne 0 ]; then
    printf 'Failure evidence: %s\n' "$work" >&2
    exit 1
fi
rm -rf -- "$work"
