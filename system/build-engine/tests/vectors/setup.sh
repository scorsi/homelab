# Source with vectors (the fixture directory) and work (a fresh private directory) set.
setup_vectors() {
    cp -R "$vectors/workspace" "$work/workspace"
    mv "$work/workspace/foundation/vectors/build.sexp.in" "$work/workspace/foundation/vectors/build.sexp"
    chmod 755 "$work/workspace/foundation/vectors/tool.sh"
    mkdir "$work/toolchain"
    cp "$vectors/launcher.sh" "$vectors/driver.sh" "$work/toolchain/"
    cp "$work/workspace/bootstrap/pins/vector/payload.sha256" "$work/toolchain/snapshot.sha256"
    chmod 755 "$work/toolchain/launcher.sh" "$work/toolchain/driver.sh"
    cat "$vectors/config.in" > "$work/config"
    printf 'toolchain-root rust %s/toolchain\n' "$work" >> "$work/config"
}
