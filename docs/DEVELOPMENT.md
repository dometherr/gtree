# Development guidelines

Gtree is a local-first native macOS application. Keep `GtreeCore` independent of the UI, use SwiftUI and AppKit for application behavior, and preserve Git's repository and index semantics. Read the [architecture](ARCHITECTURE.md) before making structural changes.

## Plan and document each release

Before implementing a new release, create a versioned brief in `docs/releases/` from the [release brief template](RELEASE_BRIEF_TEMPLATE.md). Agree the user journey, scope, design, acceptance criteria, dependencies, and security implications with the maintainer. Keep the brief current as features land. Record actual validation and scope decisions so the release pull request can identify exactly what is ready for review.

The active [0.7.1 repository picker hotfix brief](releases/0.7.1.md) contains the current release plan. Small changes within an agreed feature can update its acceptance notes without requiring a separate document.

## Work in short-lived branches

Start each change from the active release branch, which is cut from the latest published `main`. Use `feat/<description>`, `fix/<description>`, `docs/<description>`, or `chore/<description>` for focused branches. Include an issue or specification identifier when one exists.

```sh
git switch release/0.5.0
git switch -c feat/branch-file-search
```

Commit related changes together using concise Conventional Commit subjects, for example `feat(files): support branch file search`. Explain important decisions in the commit body. Keep generated builds, caches, temporary repositories, local configuration, credentials, and editor artifacts out of Git.

Review the change against the active release branch and open a pull request to that branch when it is hosted. Describe the outcome, affected functionality, verification, observed limitations, and any user-facing changes. Resolve review feedback and ensure the native checks pass. Merge the approved change into the release branch using `git merge --no-ff` and a descriptive merge commit. This preserves the feature commits and their split-and-merge path in the release graph. Delete the integrated feature branch when appropriate. Keep independent work isolated and squash merge the release pull request into `main` only after maintainer approval. Tag the resulting release commit on `main` according to the release workflow. Changes already integrated into `main` should be corrected with a new pull request or revert; do not rewrite shared history.

## PDCA

| Phase | Expected work |
| --- | --- |
| Plan | State the intended outcome, scope, constraints, acceptance criteria, and validation approach. |
| Do | Implement the smallest complete change that satisfies the criteria, with appropriate documentation and regression coverage. |
| Check | Build and run relevant automated tests. For UI changes, test the affected workflows in the actual native app, including compact window sizes and relevant empty or failure states. Before release review, run the automated security scan and manual security review. Record results. |
| Act | Address findings, rerun affected checks, and document any remaining limitations before requesting review. |

## Verification

From the repository root, run the standard checks:

```sh
./scripts/test-native.sh
./scripts/build-native.sh
codesign --verify --strict build/Gtree.app
git diff --check
```

For a maintainer review build, use `./scripts/build-native.sh --install` to refresh `/Applications/Gtree.app`, then relaunch the installed app when appropriate. The installer verifies the bundle, preserves the previous installation until replacement succeeds, and removes the development bundle's Launch Services registration. Build-only validation remains in the project directory.

Use isolated Git fixtures or the sample repository for tests that mutate repository state. Exercise the normal app entry points for functionality changes, and keep any real repository inspection read-only unless the user authorizes changes.

Use mock agent responses and fictional review fixtures for routine AI and integration tests. A live inference smoke test consumes the account holder’s usage and should only run when the maintainer explicitly requests it. Once the integration is verified, exercise consent, scope isolation, rendering, and publication locally without starting live AI turns.

For UI releases, benchmark warm panel changes, repeated request selection, and sidebar resizing with a realistic fictional large review. Aim for local state changes within 5 ms and layout within a 60 Hz frame budget (16.7 ms); measure these separately from network waits and frame presentation. Compare against the previous build, record median and worst observed update/layout times, and investigate regressions. Preserve the user’s visual settings unless measured evidence supports a change.

Run the validation scripts locally on the feature branch and repeat them on the integrated release branch. Record the results with the review before integrating. GitHub Actions are not used for this project. Allow merge commits for feature pull requests and squash merging for release pull requests. Disallow force pushes on the published `main` branch in the repository settings.

Every release candidate requires a local security scan and manual review before maintainer review. Follow the [security review](SECURITY.md), resolve actionable findings, and record the checked commit, tool results, and residual risks in the release pull request. Recheck any subsequent changes to the candidate.

## Code and dependency standards

- Prefer existing types and APIs, use clear names and keep logic in the appropriate layer.
- Keep repository mutations explicit and validated. Handle stale previews, errors, cancellation and unsupported states.
- Preserve native text selection, keyboard operation, accessibility labels and responsive panel behavior.
- Keep the application local-first. Bundle required resources, document dependency versions and preserve their licenses. Read the [renderer dependency notes](../Sources/GtreeApp/Markdown/Renderer/vendor/README.md) when updating Markdown or Mermaid.
- Record user-facing changes in [CHANGELOG.md](../CHANGELOG.md) under Unreleased. Avoid committing private data or credentials.

See [release workflow](RELEASING.md) for versioning and publishing.
