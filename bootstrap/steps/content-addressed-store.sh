# shellcheck shell=sh
# Internal step of tools/build.sh: the embedded library only, with the options of its `build`
# target. Its test kit is built by the project's own verification command.
# base and run come from tools/common.sh.
# shellcheck disable=SC2154
store_project=${base%/*}/foundation/content-addressed-store
store_lib=$run/libcontent_addressed_store.a
"$run/rust/run.sh" --edition=2024 --crate-name=content_addressed_store --crate-type=staticlib \
    --target=x86_64-unknown-linux-gnu -Copt-level=2 -Cpanic=unwind -Crelocation-model=pic \
    "$store_project/src/lib.rs" -o "$store_lib"
printf 'Content-addressed store library: %s\n' "$store_lib"
