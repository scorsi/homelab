# homelab

A personal, self-hosted computing ecosystem: from its own storage, build, packaging and system
foundations up to the applications its owner uses every day. It succeeds the
[Nagaya](https://github.com/scorsi/nagaya) monorepo.

**Status: build and storage foundations.** The [build engine](./system/build-engine/README.md)
interprets build declarations, executes actions and reuses validated results from the
[content-addressed store](./foundation/content-addressed-store/README.md).
Decisions live on `adr`, documentation on `docs`, and acceptance evidence on `milestones`.

## Layout

Projects live at `<layer>/<project>` (HOMELAB-ADR-0004). Layers, from lowest to highest, are
`foundation/`, `system/`, `infrastructure/` and `applications/`. A project never depends on a higher
layer. Anything a project installs on a host starts with `hlab-` (HOMELAB-ADR-0003).

| Layer | Project | Provides |
|---|---|---|
| `foundation/` | [`content-addressed-store`](./foundation/content-addressed-store/README.md) | An embedded library that stores immutable objects by the hash of their content. |
| `system/` | [`build-engine`](./system/build-engine/README.md) | The build language, its interpreter and the `hlab-build` command, which plans, executes and reuses actions. |

Recipes for software from outside the monorepo live in `packages/<name>/`.
