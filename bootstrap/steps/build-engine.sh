# shellcheck shell=sh
# Internal step of tools/build.sh: the build engine, linked with the store's library.
# base, run and store_lib come from tools/common.sh and the previous step.
# shellcheck disable=SC2154
engine=$("${base%/*}/system/build-engine/build" "$run" "$store_lib" "$run/build-engine")
printf 'Build engine: %s\n' "$engine"
