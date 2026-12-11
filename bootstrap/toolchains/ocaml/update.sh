# shellcheck shell=sh
# Sourced by tools/update.sh with the Debian authentication functions.
update_ocaml() {
    [ "$#" -eq 8 ] || die "usage: update.sh WORK ocaml-x86_64-linux GPGV KEYRING INRELEASE_URL PACKAGES_URL OCAML_VERSION OCAML_URL STDLIB_URL STDLIB_DEV_URL"
    authenticate_index "$1" "$2" "$3" "$4" trixie
    authenticate_package archive ocaml "$5" pool/main/o/ocaml "$6"
    authenticate_package libstdlib-ocaml libstdlib-ocaml "$5" pool/main/o/ocaml "$7"
    authenticate_package libstdlib-ocaml-dev libstdlib-ocaml-dev "$5" pool/main/o/ocaml "$8"
    publish_pin archive libstdlib-ocaml libstdlib-ocaml-dev
}
