---
id: DANDORI-ADR-0001
title: Build declarations and restricted evaluation
status: accepted
importance: architectural
owner: DANDORI
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0005, KUMIKI-ADR-0001]
---

# DANDORI-ADR-0001 — Build declarations and restricted evaluation

## Context

- Dandori needs declarations it can resolve against different workspaces to explain what changed.
  A build file must not inspect the host or execute the actions it describes.
- A new package boundary can remove an unchanged source file from its parent's inputs. The build
  language must distinguish the rule for selecting inputs from the files that currently match it.

## Decision

- Dandori owns a restricted Racket `#lang`. Its compiled executable reads build source files
  itself; it never loads compiled files found alongside them.
- Build files produce declarations. They have no access to `require`, I/O, the clock, `#reader`,
  other languages or Dandori's native execution interface.
- Each evaluation requires explicit time and memory limits, supplied directly or by reference
  to a named policy. If either is missing, evaluation cannot start. If either is exceeded,
  evaluation fails and none of that file's declarations enter the graph.
- `glob` declares a pattern for a target's inputs. Its value is not a list of matching paths:
  a build file cannot enumerate the matches or use them to generate targets.
- The evaluator passes the pattern to the Dandori core. The core resolves it in the declaring
  package against the workspace, respecting nested package boundaries. Neither the evaluator nor
  Kumiki enumerates files on behalf of the build declaration.

## Rejected alternatives

- Return a list of paths from `glob`: the build file could change the target graph by enumerating the workspace.
- Let Kumiki expand patterns: the component that executes an action could see different inputs from the planner.
- Load build files as ordinary Racket modules: their readers, imports and side effects escape the language contract.

## Consequences

- Identical declarations can resolve to different inputs. Reusing an evaluation result does not
  establish that a previous list of matching files is still valid.
- The evaluator-to-core contract describes data; it does not prescribe a serialization format.

## Verification

- A valid build file yields the same declarations whether or not a compiled file sits beside it.
  The evaluator rejects the prohibited forms and operations.
- Omit each limit in turn, then exceed each limit after producing a declaration. Each evaluation
  fails and contributes no declarations to the graph.
- Change only a comment in a build file. Its declarations remain equal; with all previous results
  available and other inputs unchanged, Dandori requests no action from Kumiki.
- Evaluating a build file before and after a matching source is added yields the same declared
  pattern; resolving it yields different inputs. A file that tries to iterate over the matches is rejected.
- Create a nested package around an existing source. The parent target loses that input, its consumer
  is affected, and an unrelated target keeps its inputs.
