# Working on the homelab as an agent

The homelab is the owner's personal computing ecosystem, built layer by layer: content-addressed
storage, build engine, package manager, Linux system, orchestration, infrastructure services and
personal applications. The goal is learning and mastery, not industrial parity. The project is at its
**foundations**: a content-addressed store and a build engine exist; the rest is designed only.

The owner talks with agents in French; everything written into the repository is in English.

## Where decisions live

- Architecture decision records (ADRs) live on the orphan branch **`adr`**, checked out as the worktree
  `adr/` at the repository root, which `main` ignores. That branch is never merged into `main`. Read
  its `README.md` and `AGENTS.md` before writing or changing an ADR.
- Documentation (guides, explanations, history) lives on the orphan branch **`docs`**, checked out as
  the worktree `docs/`, which `main` also ignores. Documentation never decides: it links to ADRs.
- Milestone entries (specification, acceptance criteria, evidence) live on the orphan branch
  **`milestones`**, checked out as the worktree `milestones/`, which `main` also ignores. Read its
  `README.md` and `AGENTS.md` before working on a milestone.
- Before changing a project, read every **accepted** `HOMELAB-ADR-*` and the accepted ADRs of the
  project's owner prefix (e.g. `BUILD-ADR-*`), plus those of any project whose contract you consume.
- An ADR written by an agent is never accepted until the owner accepts it. Do not change an accepted
  decision to make an implementation easier: report the divergence, explain it, and propose a new ADR.
- `passation-locale/` is the owner's private framing material, ignored by Git. Read it only when the
  owner points you to it; never copy it into the repository or any public output.

## Repository rules

- Projects live at `<layer>/<project>`, with descriptive English names (layers, lowest first:
  `foundation`, `system`, `infrastructure`, `applications`). A project never depends on a higher
  layer. All projects of a product share one layer. Anything a project of the homelab installs on a
  host starts with `hlab-`; software from outside the repository keeps its names. Create a
  directory only when the current milestone needs it: no skeleton projects.
- **Three systems, and a seed** (HOMELAB-ADR-0011, proposed). The build system alone builds, the test
  system alone tests, and the package system alone manages pins, packages and toolchains. `bootstrap/`
  is a seed: it makes a first build engine when none can be used, and is outside the test path. No
  test, landing check or criterion starts from it, goes through it or judges what it made.
- **No defaults.** When a choice is required, omitting it is an error, not an invitation to choose on the
  owner's behalf. Share a value or policy through an explicit reference instead of duplicating it.
- Building never upgrades anything: an upgrade is an explicit, separate action.
- No secrets in the repository, even encrypted. Not in sources, build outputs, caches, logs or prompts.
  Declarations reference secrets; they never contain values.
- Git is the interim VCS until the in-house version control can protect the sources. Commits are later
  imported by it, so signing is disabled in this repository's **local** Git configuration. Never change
  the global Git configuration.

## Commits on `main`

- Write subjects as `<scope>: <imperative subject>` in English, without a trailing period. Name the
  project or repository area that owns the change (for example `build-engine`, `bootstrap` or `repo`). Do not
  add Conventional Commits types or use the subject to signal a version bump.
- Keep each commit small enough to review on its own and focused on one coherent change. Split
  independent changes instead of putting a whole task in one commit; keep tests with the behavior
  they cover when they belong to the same change.
- Before sharing, amend the original commit for corrections to the same change. Use fixup and
  autosquash if it is not at the tip. Keep separate commits for independent changes. Do not rewrite
  already shared history without the owner's explicit approval.
- When a body is useful, explain why the change was made. For agent-made commits, add
  `+author:agent#<model-id>` on its own line at the end of the message, preceded by a blank line.
  Use the actual model ID (for example `+author:agent#gpt-6.2-sol`). Do not guess missing historical
  attribution or add `Co-authored-by` trailers. The metadata line does not change the Git author.

## Machines

- The only host available is **`shosai`** (Dell Latitude 7440, NixOS), the owner's workstation. The
  home servers are powered off.
- `shosai` is configured by Nagaya (`machines/shosai`). Do not install tools globally and do not modify the
  system. If a tool is missing, ask the owner: installing it is a change to Nagaya's `shosai`
  configuration, made by or for the owner. `shosai` moves to the homelab's own system only much later.

## Nagaya as a reference

- The previous monorepo is at `../nagaya`. Its reference revision is
  `ab8872b9d581777f1efe2c074ad1871c58a877d5`. The local checkout has uncommitted changes and a different
  `HEAD`: read files with `git -C ../nagaya show ab8872b9:<path>`, never from the working tree.
- Treat Nagaya as read-only. Never read `private/`, `secrets/`, recovery files, OpenTofu states or
  credentials, and never contact its machines.
- A README or an ADR does not prove that a feature exists. Check the code.

## Orchestration

The agent session that owns a task is its orchestrator: it splits the work, delegates units to
sub-agents, judges their reports and commits the result. It reads little code and runs few commands,
Git aside, and keeps the conversation with the owner and every decision that belongs to the owner.
[ORCHESTRATION.md](./ORCHESTRATION.md) gives the model and the effort of each kind of task.

- Delegate a unit only when its brief can say how to tell that it is done. Any other unit is a decision.
- `medium` is the default effort; a brief that asks for more says why.
- `claude-agent` and `openai` carry the routine work. Free models serve small tasks, a model of
  `opencode-go` that is not free only cross-checks a result, and the models of `opencode` that are not
  free are avoided.

## Reporting

- Cite facts as `revision:path[:lines]`. Distinguish code that exists, tests that exist, tests you actually
  ran (with command, result and platform), and intentions that are only documented.
- Do not declare your own task done without independent evidence, such as tests or a reviewer.
- When you delegate work to a sub-agent, give it the context and constraints it needs, and verify its
  important claims before relaying them.
