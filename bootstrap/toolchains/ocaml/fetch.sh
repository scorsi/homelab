# shellcheck shell=sh
# Sourced by tools/fetch.sh and tools/build.sh with the shared runtime functions.
# base and run come from tools/common.sh.
# shellcheck disable=SC2154
fetch_ocaml_archives() {
    need tar xz env uname
    [ "$(uname -sm)" = "Linux x86_64" ] || die "requires x86_64-linux"
    select_pin ocaml-x86_64-linux
    snapshot_pin archive libstdlib-ocaml libstdlib-ocaml-dev
    for package in archive libstdlib-ocaml libstdlib-ocaml-dev; do
        fetch_archive "$package.deb" "$package"
    done
}

# Debian's ocamlopt needs the core glibc profile and libzstd from the C runtime.
prepare_ocaml() {
    mkdir ocaml ocaml/distribution ocaml/drivers ocaml/home ocaml/tmp
    for package in archive libstdlib-ocaml libstdlib-ocaml-dev; do
        deb_data "$package.deb" "ocaml-$package.tar.xz"
        rm -- "$package.deb"
    done
    env -i PATH="$PATH" tar -xJf ocaml-archive.tar.xz --strip-components=3 -C ocaml/distribution \
        ./usr/bin/ocamlopt.opt
    mkdir ocaml/distribution/lib
    for package in archive libstdlib-ocaml libstdlib-ocaml-dev; do
        env -i PATH="$PATH" tar -xJf "ocaml-$package.tar.xz" --strip-components=6 -C ocaml/distribution/lib \
            ./usr/lib/x86_64-linux-gnu/ocaml/5.3.0
    done
    rm -- ocaml-archive.tar.xz ocaml-libstdlib-ocaml.tar.xz ocaml-libstdlib-ocaml-dev.tar.xz
    for driver in gcc as ld ar; do
        cp "$base/toolchains/ocaml/driver.sh" "ocaml/drivers/x86_64-linux-gnu-$driver"
    done
    cp "$base/toolchains/ocaml/run.sh" ocaml/run.sh
}
