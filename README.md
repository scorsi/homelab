# homelab

A personal, self-hosted computing ecosystem: from its own storage, build, packaging and system
foundations up to the applications its owner uses every day. It succeeds the
[Nagaya](https://github.com/scorsi/nagaya) monorepo.

Decisions live on `adr`, documentation on `docs`, and acceptance evidence on `milestones`.

## Layout

Projects live at `<layer>/<project>` (HOMELAB-ADR-0004). Layers, from lowest to highest, are
`foundation/`, `system/`, `infrastructure/` and `applications/`. A project never depends on a higher
layer. Anything a project installs on a host starts with `hlab-` (HOMELAB-ADR-0003).

Recipes for software from outside the monorepo live in `packages/<name>/`.
