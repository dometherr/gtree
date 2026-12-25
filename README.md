# Gtree

Gtree is a native, local-first Git workspace for macOS. Inspect your changes, compare branches, and manage merges and commit history from one window.

![Gtree’s Canopy workspace with a commit graph, branch navigation, and a Changes inspector](docs/screenshots/workspace.jpg)

*The screenshots show fictional Canopy repositories.*

## Get started

Gtree runs on macOS 14 or later. Building from source requires Git, Swift 6 or newer, and Xcode or Command Line Tools with the macOS 26 SDK.

From the repository root, build, install, and launch Gtree:

```sh
./scripts/build-native.sh --install
open /Applications/Gtree.app
```

Use **File → Open Repositories…** for your own project or **File → Open Sample** to explore Canopy. Each repository or linked worktree opens in its own tab.

## Inspect and stage changes

Open **Changes** to review staged and unstaged edits side by side. Select lines in Unified or Split view to stage, unstage, copy, or discard them. Use **Amend Last Commit** to update the latest commit’s message, staged content, or both.

![The Dashboard split diff alongside separate Unstaged and Staged lists and the commit composer](docs/screenshots/changes.jpg)

## Browse files and compare branches

Open **Files** to read committed source, Markdown, and Mermaid at a branch or tag. Switch the selected reference in Files to explore its contents while keeping your checkout in place.

Open **Compare** to see what the Source branch on the left changes relative to the Target on the right. **Swap** reverses the diff. Gtree remembers each repository or worktree’s branch picks while you move between views.

![Compare showing feature on the left, main on the right, and the source branch’s changes](docs/screenshots/compare.jpg)

## Edit commit history

In **History**, right-click an earlier commit on the checked-out branch and choose **Interactive Rebase from Here…**. Gtree checks the range and working tree before opening the planner. Inspect commit messages and file diffs, reorder the commits, and choose how Git should replay each one. If Git pauses, use the rebase controls in History or Changes. Use **Merge with…** to squash a contiguous range of local commits.

![Interactive Rebase showing commit subjects, dates and replay actions beside the selected commit’s message, changed files and diff](docs/screenshots/interactive-rebase.jpg)

## Resolve conflicts

When a merge or rebase stops on a conflict, open **Resolve Conflict** in Changes. Compare Base, Current, or Incoming with the editable Result, which has syntax highlighting and line numbers. Switch files from the resolver and jump between regions within a file. Once you clear the markers or confirm a file removal, **Resolve Conflict** saves and stages the result. Continue the Git operation separately.

![Gtree’s conflict resolver with a reference version on the left and the editable result on the right](docs/screenshots/conflict-resolver.jpg)

## Optional AI and hosted reviews

Connect ChatGPT to use **AI Review** on eligible local changes or request a conflict suggestion. Review the exact text before sending and edit any suggested resolution before applying it. In **Reviews**, browse hosted pull requests and their discussions, and choose which review comments to publish.

## Contribute

For a local build, run `./scripts/build-native.sh`. It writes the signed app to `build/Gtree.app`.

```sh
./scripts/test-native.sh
./scripts/build-icon.sh
./scripts/security-scan.sh
```

See the [architecture](docs/ARCHITECTURE.md), [development guidelines](docs/DEVELOPMENT.md), [release workflow](docs/RELEASING.md), [security review](docs/SECURITY.md), and [changelog](CHANGELOG.md).
