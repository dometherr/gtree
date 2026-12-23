# Release security review

Run this gate on every integrated `release/<version>` candidate before requesting maintainer review. All scans run locally with free tools. Gtree uses no GitHub Actions or paid security services.

## Automated scan

Prerequisites are Python 3.10+, curl, Git, [Gitleaks](https://github.com/gitleaks/gitleaks) and [Semgrep Community Edition](https://github.com/semgrep/semgrep). Obtain the scanners from their official distribution channels. For example, on macOS:

```sh
brew install gitleaks semgrep
```

From a clean, committed release branch run:

```sh
./scripts/security-scan.sh
```

If the tools are installed in an isolated local directory, set `GITLEAKS_BIN` and `SEMGREP_BIN` to their executable paths. The scan checks the committed snapshot and its reachable Git history. Reports are stored in ignored `.gtree/security/reports/` directories identified by commit ID, including a redacted secret report, dependency results, static-analysis JSON and a summary log. Keep reports local and share only the findings and remediation needed for review.

| Check | Coverage |
| --- | --- |
| Gitleaks | Secret patterns in reachable Git history and all tracked files, including vendored resources. |
| OSV | Pinned SwiftPM package versions and revisions, inventoried npm renderer versions and SHA-256 verification of bundled JavaScript. Only public dependency identifiers are sent to the advisory API. |
| Semgrep Community Edition | Community Swift, JavaScript and Python source rules, plus Gtree-specific Swift checks for shell execution, WebKit file access and TLS trust handling, with metrics disabled. Minified third-party renderer code is covered by the dependency inventory. |

Network access is required for the public advisory database and community rule updates. Scan failures or findings produce a nonzero exit status. Investigate the underlying results, confirm whether each issue applies, and fix actionable issues. Inspect Semgrep's JSON report for parsing warnings and manually review any unparsed source before declaring the gate complete. A confirmed high or critical issue, an exposed credential, or an incomplete required scan blocks release review. Document any lower-risk finding accepted by the maintainer with rationale and follow-up. Never commit a secret or its raw scan result. Revoke and rotate a confirmed leaked credential.

Gitleaks uses its default rules with two exact, path-scoped exceptions for false positives in the verified Mermaid 13.0.0 JavaScript bundle. Review these matches again when updating Mermaid. Never suppress an entire dependency, rule or directory to clear a finding.

## Manual source review

- Inspect every release diff affecting subprocess execution, user-provided arguments or paths, Git refs, destructive operations, shell sessions, and access to local data. Review the regression tests for hostile or stale input.
- Verify that repository previews read bounded Git objects or validated working files, and that navigation and branch browsing do not mutate a repository.
- Review Markdown and Mermaid as untrusted content. Check raw HTML escaping, strict diagram rendering, content security policy, native message handlers, allowed URL schemes and repository-relative path validation.
- Review terminal output and hyperlinks. Clipboard escape sequences must not read or modify the system clipboard. Verify normal user-initiated terminal input, Copy and Paste, and per-repository session isolation.
- Check dependency changes, matching package versions, integrity and license notices, and public upstream security advisories. Review build packaging and the local signature.
- Inspect the repository for private data, credentials, inappropriate permissions and unwanted network or hosted automation changes. Record the native tests and UI smoke checks for affected workflows.
- For hosted review changes, inspect provider OAuth and Keychain access, expiring token rotation, provider and account isolation, request host and redirect validation, and sanitized error handling. Confirm that each mutation requires a user action and rechecks the reviewed revision, and that GitLab review text cannot execute quick actions.
- For AI changes, verify the trusted publisher signature, pinned and confirmed effective OpenAI endpoints, positive tool-free ephemeral thread acknowledgement, read-only policy, private working directory, narrowly constructed subprocess environment, bounded immutable input, credential filtering, exact transfer preview and authorization, cancellation and local finding isolation. Confirm findings are restricted to the admitted text, selected findings are checked against current hosted diff lines, and publication requires an explicit user action. Use only fictional or explicitly authorized disposable content for live smoke tests.

Gtree is a local Git client and terminal. It runs with the user's macOS permissions and intentionally uses Git and the user's login shell. Use repositories and Git configuration you trust. Git hooks, external filters, credential helpers and shell initialization may execute code during operations that use them. Gtree disables filesystem-monitor hooks for its commands and avoids external diff and text conversion programs during file review. It does not provide a sandbox for a malicious local `.git` directory or shell.

## Reporting and approval

Include the tested commit, tool versions, advisory date, counts and severity of findings, remediation and retest results, manual review scope, and limitations in the release pull request. Repeat the check if the release candidate changes. The maintainer reviews the evidence before publishing `main` and the release tag.

The automated results cover known advisories and supported static-analysis rules. Embedded transitive packages inside prebuilt JavaScript distributions may not have a complete version inventory. Review upstream bundle advisories and release provenance alongside the automated results. A security scan cannot demonstrate the absence of unknown vulnerabilities or substitute for independent penetration testing.
