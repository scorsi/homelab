# Source with vectors (the fixture directory) and work (a fresh private directory) set.
setup_vectors() {
    cp -R "$vectors/workspace" "$work/workspace"
    mv "$work/workspace/foundation/vectors/build.sexp.in" "$work/workspace/foundation/vectors/build.sexp"
    chmod 755 "$work/workspace/foundation/vectors/tool.sh"
    mkdir -p "$work/toolchain/payload/empty"
    cp "$vectors/launcher.sh" "$work/toolchain/launcher.sh"
    cp "$work/workspace/bootstrap/pins/vector/payload.sha256" "$work/toolchain/snapshot.sha256"
    printf 'dot\n' > "$work/toolchain/payload/.git"
    ln -s .git "$work/toolchain/payload/alias"
    chmod 755 "$work/toolchain/launcher.sh" "$work/toolchain/payload" "$work/toolchain/payload/empty"
    chmod 644 "$work/toolchain/payload/.git"
    cat "$vectors/config.in" > "$work/config"
    printf 'toolchain-root rust %s/toolchain\n' "$work" >> "$work/config"
}
