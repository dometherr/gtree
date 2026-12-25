# Gtree

Gtree is a native, local-first Git workspace for macOS. Review and stage changes line by line, compare branches, resolve conflicts, and manage commit history from one window. Git runs locally, and AI requests show the exact text for approval before sending.

![Gtree’s conflict resolver with the Current version on the left and the editable Result on the right](docs/screenshots/conflict-resolver.jpg)

*The screenshots use fictional Canopy repositories.*

## Getting started

Gtree runs on macOS 14 or later. Building from source requires Git, Swift 6 or newer, and an Xcode or Command Line Tools installation with the macOS 26 SDK for the current window and glass effects.

From the repository root, build, install, and launch the native app:

```sh
./scripts/build-native.sh --install
open /Applications/Gtree.app
```

Run the same build-and-install command for updates, then quit and reopen Gtree. The installer verifies the signed bundle and retains the existing application until replacement succeeds. For local development, `./scripts/build-native.sh` builds and signs `build/Gtree.app`.

Use **Open repository** to select local Git folders, or **More → Open sample** to explore the fictional Canopy workspace.

## Resolve a merge or rebase conflict

Open **Resolve Conflict** from Changes. Move between conflicted files in the resolver and jump between marked regions within a file. Show Base, Current, or Incoming beside Result, then edit the result in the native editor with syntax highlighting and line numbers. **Resolve Conflict** saves and stages the file after its markers are removed or you confirm a removal. Continue the merge or rebase separately.

With a connected ChatGPT account, **Suggest Resolution with AI** previews the exact current-file text for approval. You can edit the suggested result before resolving it.

## Compare branches and edit history

Compare shows Source on the left and Target on the right. The diff shows what the source changes relative to the target, and **Swap** reverses that direction. Branch picks stay with the repository or worktree while you move between views.

![Compare branches with feature as Source, main as Target, and the resulting additions and removal in the diff](docs/screenshots/compare.jpg)

From a commit in History, open **Interactive Rebase from Here…** to reorder commits and choose actions. Gtree also surfaces rebase stops and conflicts as they occur. You can use **Merge with…** to squash a contiguous range of local commits.

![Interactive Rebase showing a fictional branch’s editable list of commits and actions](docs/screenshots/interactive-rebase.jpg)

## Review and stage changes

Changes keeps staged and unstaged edits separate. Select lines in Unified or Split view to stage, unstage, copy, or discard them. Use **Amend Last Commit** in the commit composer to update the latest commit’s message, staged content, or both.

![Changes showing separate staged and unstaged lists, a source diff, and the commit composer](docs/screenshots/changes.jpg)

Use **AI Review** in Changes to preview the eligible staged, unstaged, and untracked text before sending. In **Reviews**, work with hosted pull requests and their discussions, and review private AI findings before choosing any to publish.

## Browse files and work locally

- Browse source, Markdown, and Mermaid in **Files** at a selected branch, tag, or reference. Browsing leaves the checkout alone.
- Open repositories and linked worktrees in separate tabs. Resize panels with their dividers and use **Quick Actions** with Command-K.
- Toggle the integrated terminal with Command-J. A hidden terminal keeps its session running.

## Development

```sh
./scripts/test-native.sh
./scripts/build-icon.sh
./scripts/security-scan.sh
```

See the [architecture](docs/ARCHITECTURE.md), [development guidelines](docs/DEVELOPMENT.md), [release workflow](docs/RELEASING.md), [security review](docs/SECURITY.md), and [changelog](CHANGELOG.md).
