# Release workflow

Gtree uses [Semantic Versioning](https://semver.org/) and annotated `vMAJOR.MINOR.PATCH` tags. The `main` branch contains published releases. A local release branch gathers the next version's independently reviewed features.

## Prepare a release

- Assign the next version. Use a patch increment for compatible fixes, a minor increment for compatible features, and a major increment for breaking changes. During zero-major development, document any breaking changes explicitly.
- Prepare and review the versioned [release brief](RELEASE_BRIEF_TEMPLATE.md) in `docs/releases/` before implementing the release. Track user outcomes, design and architecture, acceptance tests, security requirements, work branches, and review decisions in the brief.
- Create `release/<version>` from the latest release on `main`. Update `CFBundleShortVersionString` and increment `CFBundleVersion` in `Packaging/Info.plist`.
- Start each independent feature, fix or documentation branch from the release branch. For parallel work, use its common release preparation commit as the base. Validate each branch and merge it into the release branch with `git merge --no-ff` after review. Preserve feature commits and their branch topology, and delete the merged feature reference once it is safe. Resolve any integration conflicts on the release branch and repeat the affected checks.
- Record user-facing changes in the changelog. Once the release is complete, move those entries under its version and run the full native tests and build, signature verification and UI smoke checks.
- Run the local [security scan and review](SECURITY.md) on the integrated release branch before requesting maintainer review. Fix actionable findings, rerun the relevant tests and scans, and include the results and remaining risks in the pull request.
- Identify the final tested release candidate by its commit SHA in the release pull request. Wait for maintainer approval before merging the pull request or creating the published version tag.

```mermaid
flowchart TD
    A[main · published version] --> B[release/next-version]
    B --> F1[feat/workspace-controls]
    B --> F2[feat/file-viewer]
    B --> F3[feat/terminal-resize]
    F1 -->|Reviewed no-ff merge| C[Release integration]
    F2 -->|Reviewed no-ff merge| C
    F3 -->|Reviewed no-ff merge| C
    C --> D[Native tests and UI validation]
    D --> S[Local security scan and review]
    S -->|Findings to resolve| C
    S -->|Checks pass| E[Release pull request]
    E -->|Approved squash merge| G[main · next release]
    G --> T[Verify matching tree and create annotated tag]
    T --> H[Publish source release manually]
```

## Hotfix releases

For a regression found after publication, create a patch release from the current published `main`, for example `release/0.7.1` after `v0.7.0`. Keep its brief focused on the defect and regression coverage. Isolate the fix in a short-lived branch, merge it into the patch release with `--no-ff`, and bump the bundle version and changelog. Run the same local native, UI and security checks as a minor release. Open a release pull request for maintainer review, squash merge after approval, verify the merged tree, and publish the new annotated tag. Preserve existing published tags. Bring the patch into any active newer release before further integration.

## Tag and publish

After maintainer approval, squash merge the reviewed release pull request into `main`. Fetch the result, verify its tree is identical to the tested candidate, and create the annotated version tag on the merged release commit. Keep published tags immutable. For example:

```sh
git switch main
git pull --ff-only origin main
git diff --exit-code release/0.6.0 main
git tag -a v0.6.0 -m "Gtree v0.6.0"
git push origin v0.6.0
```

Run the tag commands only after the tree comparison succeeds and the maintainer authorizes publication. Verify that the tag matches the bundle version and changelog and points to the merged release commit. If the merged tree differs from the tested candidate, repeat validation and security review before tagging. Publish a GitHub Release manually if desired, using its changelog section and tagged source archives. GitHub Actions are disabled for Gtree and the project contains no hosted automation workflows. Use a new patch release to correct a published release.

The local build script defaults to an ad-hoc signed macOS app for development and testing. If a trusted code-signing identity is installed, set `GTREE_SIGNING_IDENTITY` to its name or fingerprint when running the build script. Keep the same bundle identifier and signing identity across updates so macOS can associate the app with the Keychain access it previously granted. A production downloadable app requires Developer ID signing, hardened runtime, and notarization. Source releases do not include the development app bundle.

## After publication

Verify the remote branch, tag, local validation results, and matching bundle version. If a GitHub Release was published, verify its release page as well. Delete integrated short-lived branches when no longer needed, and keep the next Unreleased changelog section ready.
