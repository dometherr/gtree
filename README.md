# Gtree

Gtree is a native, local-first Git workspace for macOS. Explore a repository's history, review changes line by line, manage branches and inspect committed source and documentation from one window. Built with SwiftUI and AppKit, Gtree runs Git locally and uses a dark, emerald-accented interface with adjustable panels.

![Gtree commit graph, branches, tags and working-tree changes in the fictional Canopy repository](docs/screenshots/history.jpg)

*Canopy is a fictional sample repository. All screenshots use sample content.*

## Getting started

Gtree runs on macOS 14 or later. Building from source requires Git, Swift 6 or newer, and an Xcode or Command Line Tools installation with the macOS 26 SDK for the current window and glass effects.

From the repository root, build, install and launch the native app:

```sh
./scripts/build-native.sh --install
open /Applications/Gtree.app
```

Run the same build-and-install command for updates, then quit and reopen Gtree. The installer verifies the signed bundle, updates the existing Applications copy, and registers it with Spotlight. For development validation, `./scripts/build-native.sh` packages the Swift executable, application icon and local document renderer into `build/Gtree.app`. No Node installation or external renderer is required. Open **More → Open sample** to explore Canopy, or use **Open repository** to select one or more of your own Git folders.

## Workspace

- Open one or more Git repositories with the native folder picker. Each gets an independent tab. Gtree restores open tabs and per-repository commit drafts on launch. Use **Recent repositories** or **File → Open Recent** to reopen a closed repository.
- Drag or double-click panel dividers to adjust or reset widths. Collapse the sidebar to a compact icon rail using the sidebar icon in the floating palette or Command-Option-1. The palette includes Git actions, panel toggles, Quick Actions (Command-K), and the **More** menu for width presets, window zoom and translucency. Drag the dotted grip to reposition the palette or double-click it to reset.
- Browse or search commit history, load additional history, view branches and tags, and open individual committed-file patches.
- Open **Files** to explore all committed files and folders at the selected branch, remote reference or tag. Choose a branch in the file browser or right-click a reference and choose **Browse files**. Search paths and preview or copy file contents without switching branches.
- Use **Compare** to inspect committed differences between branches without checking them out. **Reviews** lists GitHub pull requests and GitLab merge requests, changed files, discussions and authorized review actions.
- Run an optional private AI review on an open request. Changed-file reviews include complete diffs and, when locally available within the transfer budget, the corresponding committed file contents. Inspect both in a resizable consent preview before sending, then review the private findings and choose which comments to publish.
- Markdown files open in **Preview** mode with formatted documentation, tables, repository images and Mermaid diagrams. Use **Source** to inspect the highlighted Markdown, and use diagram controls to zoom or fit wide diagrams. Document links and image paths in Files resolve against the selected Git snapshot. Rendering works offline with bundled dependencies; remote images are omitted.
- Review staged and unstaged files with collapsible folder groups and file filtering. Gtree refreshes repository state while its window is active.
- Stage or unstage all or individual files, commit, create and switch branches, merge, apply stashes, fetch, pull and push.
- Right-click a commit in History and choose **Merge with…** to squash contiguous commits on the checked-out local branch. Select the newest commit to include, review the proposed rewrite and confirm. This requires a clean working tree and a linear history segment.
- Open the native terminal using the floating palette or Command-J. Drag its top divider to resize it vertically, or double-click to restore its default height. It opens in the repository or an existing worktree for the selected local branch. Branch browsing leaves the current checkout untouched. Hiding the terminal preserves its shell session.

## Branch files and documentation

Browse the complete tree at a selected commit, branch or tag. The source viewer reads committed file content directly from Git and displays syntax highlighting on a gently translucent, rounded document surface. Its fixed line-number gutter stays outside selectable source text.

![Syntax-highlighted committed JavaScript in Canopy's branch file browser](docs/screenshots/source.jpg)

Render Markdown, including tables, checklists and Mermaid diagrams, locally inside Gtree. The Source and Preview controls let reviewers inspect either representation.

![Rendered Markdown and a Mermaid architecture diagram for the fictional Canopy workspace](docs/screenshots/branch-files.jpg)

## Line-level review

![Split diff with a selected addition and line-level staging controls in Canopy](docs/screenshots/review.jpg)

In **Unified**, use the native text selection controls, or click a line number to select the entire line. Shift-click selects a range; Command-click toggles individual lines. In **Split**, click the desired lines in either column.

- **Copy lines** copies the selected diff content without display-only line numbers. Normal Command-C copies the selected text without the displayed line-number gutter.
- **Stage lines** applies selected unstaged additions and deletions to the index.
- **Unstage lines** reverses selected staged changes in the index, keeping working files.
- **Discard selected lines** reverses selected unstaged edits after confirmation.
- **File** shows the full textual version, and the wrap control adjusts long lines. Both full-file previews automatically highlight recognized programming languages, configuration formats and Markdown.

Line actions re-read the diff and validate the source and patch before writing. Binary files, rename/copy metadata, mode changes and unresolved conflicts use file-level workflows.

## Development

```sh
./scripts/test-native.sh  # Swift Testing integration suite
./scripts/build-icon.sh   # regenerate the native app icon
./scripts/security-scan.sh # local release security scan (see security prerequisites)
```

The first build resolves the pinned SwiftTerm dependency using Swift Package Manager. Validation runs locally using the scripts above. Releases are tagged and published manually.

- `Sources/GtreeCore/` — Git data models, subprocess runner, repository API, unified diff parsing, line-action engine, sample fixture.
- `Sources/GtreeApp/` — SwiftUI/AppKit app, workspace, history, change review, design system and shared components.
- `Tests/GtreeCoreTests/` — integration tests using isolated real Git repositories.
- `Resources/` and `Packaging/` — application artwork and bundle metadata.
- `scripts/` — reproducible build, test and icon generation.

See the [architecture](docs/ARCHITECTURE.md), [development guidelines](docs/DEVELOPMENT.md), [release workflow](docs/RELEASING.md), [security review](docs/SECURITY.md) and [changelog](CHANGELOG.md).
