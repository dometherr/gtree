# Gtree development instructions

Read [development guidelines](docs/DEVELOPMENT.md), [architecture](docs/ARCHITECTURE.md), and [release workflow](docs/RELEASING.md) before changing the project.

- Follow the documented PDCA cycle and work on a short-lived branch from the active release branch for each change. Cut release branches from `main`.
- Read the active version's brief in `docs/releases/` before implementation. Keep its scope, acceptance criteria, decisions, and verification evidence current as work lands.
- Keep changes focused, preserve existing behavior, and validate the native entry points affected by the work.
- Use the test and build scripts locally before opening a pull request. Do not add or run GitHub Actions. Record actual verification and outstanding limitations in the pull request.
- Before requesting maintainer review of a release branch, run the local security scan and complete the [security review](docs/SECURITY.md) for the exact release candidate. Address findings and rerun affected checks before requesting approval.
- Integrate reviewed features into the release branch using `git merge --no-ff` to preserve their individual commits and branch paths. Squash merge an approved release pull request into `main`.
- Update the changelog for user-facing changes. Release tags and publication follow the release workflow and need maintainer authorization.
