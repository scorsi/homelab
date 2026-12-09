---
id: SEKKEIZU-ADR-0007
title: Secrets — principles
status: accepted
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: []
---

# SEKKEIZU-ADR-0007 — Secrets: principles

## Context

Agents read and act on the repository, its outputs and its mirrors, so no secret may live there, not
even encrypted. Secrets have their own lifecycle, separate from code and deployments. The vault must
never become a prerequisite for its own restoration.

## Decision

- **No secret values anywhere they can leak**, even encrypted: not in the repository, build outputs,
  caches, logs, prompts, agent snapshots or mirrors.
- **Declarations reference secrets.** A declaration states that the secret exists, which service is
  authorised to receive it, and how its initial value is provided (entered manually or generated). It
  never contains the value. Planning and building never need the value.
- **The right to receive a secret belongs to the deployed service**, not to every process on the host.
- **A secret's version is not pinned** by its consumer. A rollback neither rotates nor restores a
  value: the consumer receives the active one.
- **Only the owner rotates** an active value, through the vault's CLI. Agents and CI cannot rotate or
  overwrite one. An agent may report the need, or propose a new secret in a pull request.
- **Recovery does not depend on the vault.** The means to restore it are held outside the vault, the
  private network and the control plane, and out of agents' reach. Opening the last-resort backup
  requires the owner to act locally.
- **Cold-restore keys are kept outside the vault.** A backup that contains the vault can be decrypted
  without the vault: for example, its data key is held as an envelope encrypted to the owner's
  recovery key.

## Rejected alternatives

- Encrypted secrets in the repository: the encryption key becomes the only protection.
- Rotation declared in a pull request: a merge or a revert could replace an active value.

## Consequences

Every rotation, and every off-site recovery, needs the owner.

## Open questions

The vault milestone settles:

- storage and audit;
- temporary credentials;
- backup freshness and how backups are triggered;
- the form of the recovery means;
- the relationship with workload identities and certificates (Hanko).

## Verification

Secret scanning on sources and outputs. Once the vault exists, tests show that CI and agent identities
are refused rotation.
