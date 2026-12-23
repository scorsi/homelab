# shellcheck shell=sh
# Internal step of tools/build.sh: compile the first build engine (engine 0).
# base and run come from tools/common.sh; store_lib comes from the previous step.
# shellcheck disable=SC2154
(
    repo=${base%/*}
    project=$repo/system/build-engine
    out=$run/build-engine
    mkdir -- "$out"
    compile=$(mktemp -d "$out/.compile.XXXXXXXX")
    trap 'rm -rf -- "$compile"' 0
    cd "$compile" || exit 1

    GLIBC_RUNTIME_DIR=$run/glibc-runtime
    # shellcheck source=../toolchains/glibc-runtime/env.sh
    . "$GLIBC_RUNTIME_DIR/env.sh"
    # shellcheck source=../tools/shell-quote.sh
    . "$base/tools/shell-quote.sh"
    zig=$run/zig/run.sh
    ocamlopt=$run/ocaml/run.sh
    ocaml_where=$("$ocamlopt" -where)
    runtime=$out/lib
    mkdir "$runtime"
    cp -a "$GLIBC_LOADER" "$GLIBC_LIBDIR/libc.so.6" "$GLIBC_LIBDIR/libm.so.6" "$runtime/"
    "$zig" cc -target "$GLIBC_TARGET" -O2 -Wall -Wextra -Werror \
        "-I$ocaml_where" -c "$project/src/platform_stubs.c" -o platform_stubs.o

    # Override only the link driver. The OCaml bootstrap's assembler already
    # invokes pinned Zig, but its link driver would embed its own library paths.
    printf '%s\n%s\n' "$zig" "$GLIBC_TARGET" > zig-link.conf
    cat > zig-link <<'EOF'
#!/bin/sh
set -eu
{
    IFS= read -r zig
    IFS= read -r target
} < zig-link.conf
export PATH="$BOOTSTRAP_PATH"
exec "$zig" cc -target "$target" "$@"
EOF
    chmod 700 zig-link

    sexp=$repo/foundation/sexp-lang/src
    lang=$repo/system/build-lang/src
    rust_rules=$repo/system/build-rules-rust/src
    c_rules=$repo/system/build-rules-c/src
    ocaml_rules=$repo/system/build-rules-ocaml/src
    cli=$repo/system/build-cli/src
    cp "$sexp/"*.ml "$sexp/"*.mli "$project/src/"*.ml "$project/src/"*.mli "$lang/"*.ml "$lang/"*.mli \
        "$rust_rules/"*.ml "$rust_rules/"*.mli "$ocaml_rules/"*.ml "$ocaml_rules/"*.mli \
        "$c_rules/"*.ml "$c_rules/"*.mli \
        "$cli/"*.ml .
    "$zig" cc -target "$GLIBC_TARGET" -O2 -Wall -Wextra -Werror \
        "-I$ocaml_where" "-I$repo/foundation/content-addressed-store/include" \
        -c "$project/src/store_stubs.c" -o store_stubs.o
    # ocamlopt quotes a positional archive path, but treats -ccopt as shell text.
    "$ocamlopt" -I +unix -cc ./zig-link -o "$out/hlab-build" unix.cmxa \
        sexp_budget.mli sexp_budget.ml sexp_number.mli sexp_number.ml sexp_value.mli sexp_value.ml \
        sexp_printer.mli sexp_printer.ml sexp_reader.mli sexp_reader.ml sexp_module.mli sexp_module.ml \
        sexp_eval.mli sexp_eval.ml sexp_kernel.mli sexp_kernel.ml sexp_describe.mli sexp_describe.ml \
        lexical.ml declaration.mli declaration.ml budget.ml number.ml reader.ml syntax.ml \
        value.ml declarations.ml evaluator.mli evaluator.ml \
        common.ml cas_ref.mli cas_ref.ml blake3_digest.mli blake3_digest.ml action_key.mli action_key.ml \
        build_native.mli build_native.ml \
        artifact.mli artifact.ml c_abi.ml formats.ml platform.ml platform_stubs.o store.mli store.ml store_stubs.o \
        action.mli action.ml rule.mli rule.ml files_rules.mli files_rules.ml rust_rules.mli rust_rules.ml \
        config.ml toolchain_catalog.ml discovery.ml glob.ml inputs.ml \
        graph.ml summary.mli summary.ml build_index.mli build_index.ml build_resolver.mli build_resolver.ml \
        build_host.mli build_host.ml \
        index.mli index.ml watch.ml toolchain.ml build_paths.ml scratch.ml execution.mli execution.ml \
        workspace.ml \
        c_rules.mli c_rules.ml ocaml_rules.mli ocaml_rules.ml \
        "$store_lib" -cclib -lunwind -cclib -lutil -cclib -lrt \
        -cclib -pthread -cclib -lm -cclib -ldl \
        plan.ml build_command.ml arguments.ml cli.ml \
        -ccopt "$(shell_quote "-L$runtime")" -ccopt "$(shell_quote "-Wl,-rpath,$runtime")" \
        -ccopt "$(shell_quote "-Wl,--dynamic-linker,$runtime/${GLIBC_LOADER##*/}")"
    printf 'Build engine: %s/hlab-build\n' "$out"
)
