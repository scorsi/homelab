# Working on ADRs as an agent

The repository-wide rules are in `AGENTS.md` on `main`, in the parent directory `..`. Here, the rules of
[SEKKEIZU-ADR-0001](./SEKKEIZU-ADR-0001-architecture-decision-records.md) apply:

- **Never** set `status: accepted` or `rejected`, and never fill `accepted`. Only the owner does.
- Never edit the body of an accepted ADR. To change a decision, write a new ADR that `supersedes` it.
  To clarify one, propose an appended `## Amendment (YYYY-MM-DD)` section for the owner to accept.
- Name files `<OWNER>-ADR-<NNNN>-<slug>.md`. The owner prefix is the project that must uphold the
  decision; `SEKKEIZU` is reserved for repository-wide rules. Take the next unused number for that owner,
  and never reuse one.
- Start from [`TEMPLATE.md`](./TEMPLATE.md). Every front-matter field is required; write empty values
  explicitly.
- Keep every ADR self-contained. Restate the owner's requirements in its context, and never reference
  private or temporary material such as `passation-locale/` or conversation transcripts.
- When an ADR formalises an item of [`BACKLOG.md`](./BACKLOG.md), remove that item from the backlog.
- Describe the target, not the path to it. Leave out the current state of machines, the pinned
  versions, the previous repositories and dated facts: they become false. Put temporary arrangements in
  the register of `README.md`, and pinned versions in the configuration.
- Keep ADRs short: about 50 to 80 lines. Write each fact once, in bullets, and leave out narrative.
  Owners and future agents read them often.
- Weigh the credible options fairly, keep each rejected alternative with its reason on one line, and
  cite facts with their source. A proposal is not a fact.
- Update the index in [`README.md`](./README.md) whenever you add an ADR or change its status.
- Write no ADR for implementation details. Minor decisions the owner has made go in the register in
  `README.md`.
- Commit ADR changes on this branch only, separately from any code change on `main`.
