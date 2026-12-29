# Orchestrating work with sub-agents

How the agent session that owns a task splits it and delegates it. The orchestrator of the homelab's
infrastructure (M0015) is another subject.

## Units and briefs

- The orchestrator plans, writes the briefs, dispatches, judges the reports and commits. It keeps the
  conversation with the owner and every decision that belongs to the owner.
- It reads little code and runs few commands, Git aside. Searching, reading, changing and checking are
  delegated, and it judges from the reports.
- It delegates a unit only when its brief can say how to tell that the unit is done: a command for a
  change, the owner's acceptance for a proposal. Any other unit is a decision, for a designer or for
  the owner.
- It delegates only what the repository states in writing. What exists only in the conversation with
  the owner stays with the orchestrator.
- Units that run in parallel work in separate worktrees under `/tmp/opencode/` and never edit the same
  files.
- A sub-agent starts with an empty context, so the brief is all it knows. A brief gives the role, the
  goal and the model reference; the decision to apply, cited as `revision:path[:lines]`, or the
  question to settle; the scope and what stays untouched; the rules and ADRs that bind; the check to
  run and the result to expect; and what to report.
- An agent other than the author verifies a unit: it runs the check and reads the change against its
  specification. The orchestrator commits a unit once verified, on its own, and its report says who ran
  what.

## What is wanted, before what exists

- Before replacing a check by another, ask the owner whether what it checks is still wanted. A
  script, a criterion and a step carry the frame in which they were written.
- A removal rule of the form "nothing that the old one sees alone" keeps the old frame whole. State
  what is wanted of the new thing, and remove the old one on that.
- When a frozen criterion names a tool that is going, do not read it as another tool: report it.
- A temporary arrangement of the register is not a design to complete. Ask which system has the
  duty in the end, and build nothing that the end removes.
- The owner's words outrank the documents. Record them verbatim, and correct the documents that
  cross them in the same pass, the accepted ones by a proposal.

## Models and efforts

A model reference reads `provider/model#effort`. Tests and reviews go to a model family other than the
implementer's.

| Task | Model reference |
|---|---|
| Locate code or a fact | `explore` on `claude-agent/haiku#low` |
| Small task that a command checks: a rename, a regenerated list, a line in a build file | a free model, else `claude-agent/haiku#medium` |
| State a fact about the code in prose, such as a line of a README | `claude-agent/sonnet#medium` |
| Apply a written decision, or a round of corrections, inside one project | `claude-agent/sonnet#medium` or `openai/gpt-6.2-sol#medium` |
| Apply a written decision across projects or on a contract: the C ABI, a format, a protocol between processes, supervision | `claude-agent/opus#medium` |
| Write tests from a specification | `openai/gpt-6.2-sol#medium` |
| Design an adversarial matrix: injections, faults between processes | `openai/gpt-6.2-sol#high` |
| Review a change | `openai/gpt-6.2-sol#medium`; `#high` on a contract |
| Correct the wording of a specification without changing its meaning | `claude-agent/opus#medium` |
| Decide: a specification, a contract, an invariant, a plan, a disputed review | `claude-agent/fable#high` |

- `medium` is the default effort. A brief that asks for more says why, and `xhigh` or `max` comes only
  when the owner asks. Where a model has no `medium`, `high` takes its place.
- Effort belongs to a step, not to a unit: an approach is settled at `high` and applied at `medium`.

## Providers

- `claude-agent` and `openai` carry the routine work. Spread it over both.
- The catalog lists free models at no cost. Prefer them for small tasks, in this order:
  `opencode-go/iceman-contributor-free`, `opencode-go/beam-contributor#medium`,
  `opencode/deepseek-v4.1-flash-free#high`.
- A model of `opencode-go` that is not free only crosses a result with a third model family. Avoid the
  models of `opencode` that are not free.

## Quota and failures

- An orchestrator does not know how much quota a provider has left. A dispatch that fails for lack of
  quota is not a failed attempt: send the unit to a model of the same kind on another provider, and say
  so when tests or a review lose their independence. A unit whose kind has no model left waits.
- When the provider of the orchestrator runs out, the session stops. The orchestrator keeps its plan in
  writing under `/tmp/opencode/`, with the state and the branch of each unit, so that the next session
  resumes.
- Before a second attempt, read the report: the cause is often the brief. Otherwise change one thing:
  the effort when the agent stopped short or skipped the check, the model when it misunderstood or took
  a wrong approach.
- After two failed attempts on the same brief, make no third and report to the owner.
