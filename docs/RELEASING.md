# Release workflow

Gtree uses [Semantic Versioning](https://semver.org/) and annotated `vMAJOR.MINOR.PATCH` tags. The `main` branch contains published releases. A local release branch gathers the next version's independently reviewed features.

## Prepare a release

- Assign the next version. Use a patch increment for compatible fixes, a minor increment for compatible features, and a major increment for breaking changes. During zero-major development, document any breaking changes explicitly.
- Create `release/<version>` from the latest release on `main`. Update `CFBundleShortVersionString` and increment `CFBundleVersion` in `Packaging/Info.plist`.
- Start each independent feature, fix or documentation branch from the release branch. For parallel work, use its common release preparation commit as the base. Validate each branch and squash merge it into the release branch after review. Resolve any integration conflicts on the release branch and repeat the affected checks.
- Record user-facing changes in the changelog. Once the release is complete, move those entries under its version and run the full native tests and build, signature verification and UI smoke checks.
- Run the local [security scan and review](SECURITY.md) on the integrated release branch before requesting maintainer review. Fix actionable findings, rerun the relevant tests and scans, and include the results and remaining risks in the pull request.
- Create an annotated version tag on the final, tested release commit. A local tag is a release candidate until authorized for publication. Do not push the tag until `main` includes its commit.

```mermaid
flowchart TD
    A[main · published version] --> B[release/next-version]
    B --> F1[feat/history-squash]
    B --> F2[feat/terminal]
    B --> F3[feat/recent-repositories]
    B --> F4[feat/sidebar-rail]
    F1 -->|Reviewed squash| C[Release integration]
    F2 -->|Reviewed squash| C
    F3 -->|Reviewed squash| C
    F4 -->|Reviewed squash| C
    C --> D[Native tests and UI validation]
    D --> S[Local security scan and review]
    S -->|Findings to resolve| C
    S -->|Reviewed| E[Annotated version tag]
    E -->|Approved fast-forward| G[main · next release]
    G --> H[Publish source release manually]
```

## Tag and publish

Once the maintainer approves publication, advance `main` to the tagged release commit using a fast-forward merge. Keep released tags immutable. For example:

```sh
git switch release/0.5.0
git tag -a v0.5.0 -m "Gtree v0.5.0"
git switch main
git merge --ff-only release/0.5.0
git push origin main
git push origin v0.5.0
```

Before publication, locally verify that the tag matches the app version, has a changelog entry, and points to the tested release commit on `main`. Publish a GitHub Release manually if desired, using its changelog section and tagged source archives. GitHub Actions are disabled for Gtree and the project contains no hosted automation workflows. Use a new patch release to correct a published release.

The local build script produces an ad-hoc signed macOS app for development and testing. A production downloadable app requires Developer ID signing and notarization. Source releases do not include the development app bundle.

## After publication

Verify the remote branch, tag, local validation results, and matching bundle version. If a GitHub Release was published, verify its release page as well. Delete integrated short-lived branches when no longer needed, and keep the next Unreleased changelog section ready.
