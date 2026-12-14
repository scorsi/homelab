---
id: BUILD-ENGINE-ADR-0001
title: Build declarations and restricted evaluation
status: accepted
importance: architectural
owner: BUILD-ENGINE
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0005, BUILD-ENGINE-ADR-0002]
---

# BUILD-ENGINE-ADR-0001 — Build declarations and restricted evaluation

## Context

- The build engine needs declarations it can resolve against different workspaces to explain what
  changed. A build file must not inspect the host or execute the actions it describes.
- A workspace holds thousands of build files; evaluating them must take a fraction of the build.
- A new package boundary can remove an unchanged source file from its parent's inputs. The build
  language must distinguish the rule for selecting inputs from the files that currently match it.

## Decision

- Build files are S-expression data in a small language that the build engine interprets natively,
  in its own process. Its first line names the language and its version.
- The reader accepts data syntax only: no reader extensions, no imports, no other language.
- Evaluation runs in a fresh namespace holding a fixed set of pure bindings and the declaration forms.
  Every other identifier is rejected: a build file has no I/O, clock, randomness, access to other
  files or access to the build engine's interfaces.
- Build files produce declarations, nothing else.
- Each evaluation requires explicit time and memory limits, supplied directly or by reference to a
  named policy. If either is missing, evaluation cannot start. If either is exceeded, evaluation fails
  and none of that file's declarations enter the graph.
- `glob` declares a pattern for a target's inputs. Its value is not a list of matching paths: a build
  file cannot enumerate the matches or use them to generate targets.
- The engine's core resolves the pattern in the declaring package against the workspace, respecting
  nested package boundaries. Neither the evaluator nor action execution enumerates files on behalf of
  a build declaration.

## Rejected alternatives

- Starlark: a larger language than needed, with its own interpreter to embed or reimplement.
- Lua: a general-purpose runtime whose I/O and modules must be stripped and kept stripped.
- Build files in OCaml: they would have to be compiled, and could reach the whole standard library.
- An external Racket `#lang` evaluator: an order of magnitude slower per file than a native
  interpreter, and tens of megabytes of runtime in every distribution.
- Return a list of paths from `glob`: the build file could change the target graph by enumerating
  the workspace.
- Expand patterns at execution: execution could see different inputs from the planner.

## Consequences

- The build engine maintains its own reader and evaluator, and their error codes.
- Identical declarations can resolve to different inputs. Reusing an evaluation result does not
  establish that a previous list of matching files is still valid.
- The evaluator-to-core contract describes data; it does not prescribe a serialization format.

## Verification

- A valid build file yields the same declarations whatever files sit beside it. The evaluator rejects
  the prohibited syntax, identifiers and operations.
- Omit each limit in turn, then exceed each limit after producing a declaration. Each evaluation
  fails and contributes no declarations to the graph.
- Change only a comment in a build file. Its declarations remain equal; with all previous results
  available and other inputs unchanged, the build engine executes no action.
- Evaluating a build file before and after a matching source is added yields the same declared
  pattern; resolving it yields different inputs. A file that tries to iterate over the matches is
  rejected.
- Create a nested package around an existing source. The parent target loses that input, its consumer
  is affected, and an unrelated target keeps its inputs.
