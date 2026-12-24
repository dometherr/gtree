# Release brief · <version>

Status: Draft / Approved / In progress / Candidate / Released  
Baseline: <published branch and verified commit>  
Maintainer: <decision owner>

## Objective

Describe the problem, intended users, and one coherent workflow the release improves.

## Scope and acceptance

| ID | User outcome | Acceptance criteria | Status |
| --- | --- | --- | --- |
| R1 | <action and benefit> | <observable outcome, including failure states> | Planned |

Identify deferred work explicitly. Changes to the agreed scope should be recorded with the reason, impact, and maintainer decision.

## Design and architecture

Record the intended user journey, screen sketch, interfaces, dependencies, data ownership, and trust boundaries. Prefer diagrams where they make interactions clearer. List architectural decisions and alternatives only when they affect implementation.

## Delivery plan

| Work | Branch | Dependencies | Verification |
| --- | --- | --- | --- |
| <focused change> | <feat/fix/docs branch> | <prerequisites> | <checks> |

Use the release branch as the common integration point. Integrate reviewed work with no-fast-forward merges and remove merged branch references.

## Security and privacy

Identify data handled, credential storage, authorized actions, untrusted inputs, external destinations, and the security checks needed for the release. Follow [SECURITY.md](SECURITY.md).

## Verification and release

- [ ] Scope and design reviewed with the maintainer.
- [ ] Feature-level acceptance criteria verified.
- [ ] Integrated tests, build, and native UI checks recorded.
- [ ] Security scan and manual review recorded for the exact candidate.
- [ ] Release pull request approved and merged according to the Git workflow.
- [ ] Merged tree verified against the candidate, and annotated tag published with authorization.

Record actual commands, results, tested commits, relevant limitations, and review decisions instead of marking planned work complete. See [RELEASING.md](RELEASING.md).

## Decision log

| Date | Decision and rationale | Status |
| --- | --- | --- |
| <date> | <decision> | Proposed / Accepted / Deferred |
