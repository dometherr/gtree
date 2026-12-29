# Gtree architecture

## Product direction

Gtree is a native macOS Git workspace for developers. Daily review and branch management should be fast, understandable and local. Git remains responsible for repository semantics; the application provides visual context, selects exact changes, invokes Git and shows the resulting state.

## Technology

| Layer | Technology |
| --- | --- |
| Desktop UI | Swift 6, SwiftUI, with AppKit where precise native behavior is required |
| Repository operations | Swift actor and Foundation Process, using Git CLI |
| Hosted reviews | Provider-neutral Swift models, GitHub REST/GraphQL and GitLab REST/GraphQL over ephemeral URLSession |
| Account credentials | macOS login Keychain, OAuth device authorization and PKCE |
| AI review | Isolated local Codex app-server via JSON-RPC over standard input/output |
| Embedded terminal | Pinned SwiftTerm package, native AppKit view and local pseudo-terminal (PTY) |
| Build | Swift Package Manager; shell script packages and signs a macOS application bundle |
| Validation | Swift Testing integration checks with temporary repositories |
| Presentation | A shared charcoal and emerald design system, optional native behind-window material |

The original web prototype was created for the first exploratory version when package installation was unavailable. Its JavaScript files were retained after the native migration, which left an obsolete stack and confusing layout. They now reside in the ignored local backup `.gtree/legacy-web/`. The application is built with Swift and uses the system WebKit component for Markdown rendering with bundled local JavaScript libraries. No Node installation or external renderer is required.

## Source structure

```
Package.swift
Sources/
  GtreeCore/
    Models/             Git value types
    Git/                command execution, repository API, diff parsing and line actions
    Hosting/            provider models, authentication, Keychain, HTTP requests and hosted review adapters
    AgentReview/        bounded review context and isolated Codex adapter
    SourceReview/       source syntax and repository document links
  GtreeApp/
    App/                native entry point, commands and lifecycle
    Changes/            inspector, editor and split comparison
    Files/              working and committed trees and file previews
    Markdown/           embedded WebKit document renderer and local assets
    History/            graph and commit history
    Hosting/            native account settings and system authentication session
    Reviews/            native hosted review workspace, local sample and private agent review state
    Workspace/          repository tabs, state and navigation
    Design/             shared styles, materials and window controls
    Shared/             prompts and quick actions
Tests/GtreeCoreTests/    isolated repository integration tests
Tests/GtreeAppTests/     native AppKit behavior and security regression tests
Resources/               PNG and ICNS artwork
Packaging/               Info.plist
scripts/                 build, test and artwork generation
```

The UI consumes the public Git core API, and the core has no UI dependency. GitService serializes repository operations behind an actor. The command runner passes argument vectors directly to Git, normalizes command context and bounds command execution time. Native UI state and delegate callbacks remain on the main actor.

Workspace state tracks the active repository and independently restores tabs and drafts. Repository inspection and mutation run asynchronously, and selected-file previews are protected from stale results. Git status, references and history are read from machine-readable Git output.

The workspace persists a bounded, deduplicated recent-repository list in user defaults. The expanded sidebar and compact icon rail share the same repository navigation state.

## History rewriting

The core prepares a squash plan against the checked-out branch's current HEAD and verifies the same state again before execution. A clean worktree and contiguous linear segment are required. A private sequence editor validates Git's rebase plan and changes only the selected descendant commits to squash entries. Other references are left untouched. The UI presents the selected range and asks for confirmation before invoking Git.

## Terminal sessions

The terminal uses SwiftTerm 1.19.0 with a local login shell and a pseudo-terminal. SwiftPM locks the dependency in `Package.resolved`; the native build includes its resources and license notices in the application bundle. The shell works offline once built.

Each open repository keeps its own terminal session. The launch location resolves an existing worktree for a selected local branch, otherwise it uses the active checkout. Browsing branches, tags or remote references never creates a worktree or switches the checked-out branch. Hiding the terminal preserves the shell, while closing its session or repository terminates it.

The terminal panel persists its preferred height and clamps it to the available workspace. Its native divider resizes the same shell session and can reset the height. The terminal output delegate forwards PTY input and resize events while denying programmatic clipboard reads and writes. Normal user-initiated clipboard operations use the native terminal view. Terminal links are limited to web and email URL schemes. See the [security review](SECURITY.md) for the local Git and shell trust boundary.

## Branch file browsing

Files shows the current checkout using NUL-delimited Git index and non-ignored untracked paths, with working-tree deletions omitted and change badges sourced from repository status. Working previews use bounded reads beneath the repository directory and display symlink target text without following the link. Selecting another branch or tag resolves its commit and uses immutable Git tree and blob objects. Browsing either source leaves the checkout and index intact. Preview reads are bounded to 2 MB and binary data is handled separately from UTF-8 text. AppKit stores exact source text for selection and syntax highlighting, while a clipped sibling view renders the visible line numbers outside the text storage.

## Branch comparison

The Compare workspace accepts two local or remote-tracking branch references. GitService checks the complete ref names and resolves both tips to immutable commit IDs. It reports the source-only and target-only commit counts, whether the branches share an ancestor, and the file changes between the two committed trees. Selected-file diffs use the same captured IDs and rename-aware path parsing even if a reference moves while the comparison is open. The native workspace reuses unified and split diff editors and supports reversing the comparison direction. A refresh resolves both tips again. The checkout, staging area and working files are independent of the comparison.

## Line-level operations

The diff engine parses Git's unified patch into typed lines with stable identities within the current preview. Gtree selects additions and deletions and reconstructs the desired content from validated source lines. It creates a context-rich patch with Git and uses Git's applicability check before applying the patch to either the index or working tree. It rejects stale previews. Unstaged content, index contents and committed content are distinct surfaces, which is central to predictable staging behavior.

Destructive discard operations require confirmation. Binary files and mode changes can use file-level actions. Conflicts use the operation recovery controls.

The Changes workspace can restore one tracked working file from its index entry, unlink a regular file or symlink from the worktree, or stash a single path through Git. Discard and removal recheck the worktree, index and selected file identity after confirmation. Removal opens the parent directory without following symlinks and preserves the index. Single-file stash requires that other paths have no staged edits because Git can include them in the stash's index parent.

## Hosted and AI reviews

Hosting accounts are independent of local Git transport. The hosting service verifies OAuth identities, keeps expiring credentials in the macOS Keychain and serializes token rotation. Provider adapters normalize request states, revisions, changed files, discussions and merge capabilities. The review workspace is scoped to a repository, remote, account and reviewed revision. Provider mutations use verified revisions and server-side merge rules. The Canopy sample implements the same review interface entirely in memory. Review navigation coalesces duplicate selections and uses a per-account, per-remote memory-only cache of up to four recent inactive request snapshots, with a 16 MB text budget. Cached requests are restored immediately, with revalidation on selection after 60 seconds. Explicit refresh always checks current request metadata and discussions; immutable file diffs are reused only when the complete revision, request identity and changed-file count agree. Account or remote changes discard cached snapshots and request lists. The three request states have independent bounded lists, and a cold selection progressively publishes verified metadata, files and discussions with loading placeholders. Selected-file diff parsing runs off the main actor. The open-request header uses a single adaptive layout for action controls. An immutable anchor index is built off the main actor once for each changed snapshot and reused by finding cards and diff annotation navigation. The review inspector owns its interactive AI state, while the diff observes only annotation-relevant changes. Review context preparation also runs off the main actor. Hosted mutations and AI transfer continue to revalidate the selected revision.

The AI interface sends bounded, explicitly approved text to the local Codex app-server. The runtime uses the existing ChatGPT sign-in and a private temporary working directory. Gtree checks the official publisher signature before launch, pins the built-in OpenAI provider to the ChatGPT Codex backend and verifies both effective configuration and provider route before account access. ChatGPT OAuth review requests use the Codex inference endpoint; the API-key endpoint is rejected. It requires positive acknowledgement of an isolated, ephemeral, read-only thread with no external environments, loaded instruction sources or non-private workspace roots before transferring text. Credential-like paths and known token patterns are excluded, and the admission check is repeated at the transfer boundary. Consent displays the exact immutable files, question and included same-scope conversation. The client retains only findings anchored to the admitted source, patch or selected lines. Changed-files and current-file reviews prioritize the provider patch and supplement it with complete locally available after-files from the exact reviewed head, provided the patch's after-lines match the blob and credential and byte filters pass. No checkout, working-copy read, Git replace object or lazy network fetch participates. The supplemental text consumes only the remaining shared context budget and does not extend the patch's admissible coordinates. The resizable consent sheet shows both the diff and committed source, plus coverage and omissions. A focused follow-up is a separate user-approved inference, with history keyed to the exact patch and supplemental context. AI code review and follow-up questions require an open hosted request; Gtree verifies its current provider state and revision again before transferring review context. AI findings and conversation are session-local and scoped to the reviewed request and revision, with single-line conversation history additionally isolated by file, side, line and the exact approved context fingerprint. Earlier findings are included in follow-up context only when generated from that same approved scope. Private inline annotations are presentation values separate from hosted discussions. The reviewer can select and edit findings before publishing them; the provider adapter verifies the chosen line anchors again. AI request-description drafting remains a separate authoring action. The full release acceptance criteria and remaining integration checks are tracked in the [0.7.0 release brief](releases/0.7.0.md).

## PDCA

### Plan

Focus on day-to-day Git review, multi-repository navigation, feedback and the ability to handle only the desired changes.

### Do

- Reorganized the native Swift code into an application target and UI-independent Git library.
- Added native text selection, selected-line copying, staging, unstaging and confirmed discard.
- Added optional translucent AppKit material, animated state changes and hover/press effects, with reduced-motion and reduced-transparency preferences.
- Added incremental commit history, refreshed repository status, persistent drafts and bounded Git command execution.

### Check

Build and run the Swift Testing suite using isolated real Git repositories. Verify the native app's behavior on the sample repository and inspect its normal read-only workflow on an existing repository.

### Act

Keep iterating against observed usability issues. Remaining product work includes a local branch merge review with explicit merge-commit, squash and fast-forward strategies, an explicit rebase/conflict editor, hunk-oriented operations, Git reflog recovery history, comprehensive remote and authentication workflows, and broader accessibility/performance and distribution testing. The local app is ad-hoc signed; external distribution would require a Developer ID signature and notarization.

## References

- [Git apply](https://git-scm.com/docs/git-apply)
- [Git status](https://git-scm.com/docs/git-status)
- [Git log](https://git-scm.com/docs/git-log)
- [AppKit visual effect blending](https://developer.apple.com/documentation/appkit/nsvisualeffectview/blendingmode-swift.enum/behindwindow)
