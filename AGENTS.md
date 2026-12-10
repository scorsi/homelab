# Working on milestones as an agent

The repository-wide rules are in `AGENTS.md` on `main`, in the parent directory `..`.

- **Never** set `status` to `opened`, `closed` or `abandoned`, and never fill `opened` or `closed`. Only
  the owner does.
- Once an entry is `opened`, do not change its goal, scope or acceptance criteria. Propose the change to
  the owner instead.
- An entry applies ADRs and never decides. When work reveals a missing or wrong decision, record it under
  *Divergences* and report it. Never work around an accepted ADR.
- Fill *Evidence* only with what was actually run: command, result, platform and revision. Code that
  exists, tests that exist and tests that ran are different things; say which is which.
- Do not declare a milestone done. A separate review checks the evidence before the owner closes it.
- Keep entries in English, self-contained and publishable: no secrets, no private infrastructure data,
  and no reference to private or temporary material.
- Update the index in [`README.md`](./README.md) whenever you add an entry or its status changes.
- Commit on this branch only, separately from code on `main` and decisions on `adr`.
