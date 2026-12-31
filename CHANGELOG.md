# Changelog

## Unreleased

## 0.10.0

- Center the Branch Graph resize handle between the canvas and commit inspector.

- Browse changed files in a collapsible file tree by default in Compare, Reviews, and commit inspectors. Switch to a flat list from the file filter. Drag the divider inside a commit inspector to resize its file tree and diff independently. Compact inspectors use a tree picker.

- Clear the selected branch or reference filter below commit search in History.

- Review working-tree changes with more specific AI guidance for correctness, security, data integrity, performance, and testing. See private findings on the affected diff lines in Changes, with file counts, review coverage, and filters.

- Use the Back and Forward chevrons above the Files tree to revisit previews. After following a relative Markdown link, Back returns you to the reading position you left.

- Hide Overview to expand the main panel immediately. The floating controls overlay the panel in their automatic position.

## 0.9.2

- Keep review diffs visible in short windows and give the floating controls their own row when Overview is hidden. Align the Changes diff controls with Compare and clarify Compare before branch selection.

- Give Gtree a new Canopy app icon with emerald branches and small round commit dots.

- Discard all unstaged changes from the Unstaged header. Confirm which types of files will be reset or removed while preserving staged work.

- Discard a file’s unstaged changes, remove its working copy, or stash that file from Changes. Use Stash All from the Changes header to save the entire worktree.

## 0.9.1

- Browse staged, modified and untracked files in the checked-out branch’s Files panel. Preview their working contents and see the same status badges as in Changes.

## 0.9.0

- Open Branch Graph from commit History to see the loaded history fitted to a horizontal canvas. Switch between local branches and locally stored remote-tracking branches. Drag to pan, zoom around the pointer with the mouse wheel or pinch, or enter a scale beside Fit.

- Keep the floating controls in place when showing or hiding the repository overview. With Overview hidden, History and other panels use the full available height underneath the dock.

- Hover over a Branch Graph commit circle or its callout to preview the subject, author, date and branch context. Select it to inspect the commit and its diffs in a resizable pane. Choose a topic and base to highlight their relationship or focus the graph on their history.

- Open discussion badges with visible counts in unified and split review diffs. Read replies in alternating rows beneath the code line, reply or resolve in place, or use the Discussion panel. Reply in Diff places keyboard focus in the composer.

- Keep the dismiss button close to short workspace and review notices while longer notices wrap.

- Delete an exact local tag from References after confirming the repository and tag object.

- Right-click a repository tab to close it, the tabs to its right, or all other tabs.

- Open pull requests to the rendered Description tab in the resizable Reviews workspace, see when GitHub is still checking mergeability, and open the selected pull request on GitHub from its header.

- Filter local and remote branches and navigate collapsible branch folders in either sidebar layout.

- Show a clean working tree and a shortcut to History in Changes while keeping message-only amend available.

- See the branch upstream and sync counts in both headers. The headers identify missing and gone upstreams.

- See paused merges and rebases, remaining conflicts, and a shortcut to recovery from the workspace footer.

- Keep ordinary commit drafts intact while a merge or rebase is paused. Use the operation controls to continue after staging resolutions.

- Place the floating controls beside the repository title when there is room. Reset the dock to the automatic position for the current workspace layout.

## 0.8.0

- Show Source on the left and Target on the right in Compare. Default Target to main and remember branch selections when switching views.

- Show a pointing-hand cursor and close-positioned Gtree action tooltips on icon-only controls, including the floating dock, with keyboard and accessibility support.

- Request a conflict suggestion from the right end of the resolver’s file toolbar after reviewing the exact text to send, then decide whether to copy the suggestion into the result editor.

- Review staged, unstaged and untracked local changes privately through AI Review in the Changes inspector, with an exact consent preview and a disabled state when there are no changes.

- Inspect full commit messages and committed diffs in the adjustable Interactive Rebase inspector. Planner rows show author dates alongside commit hashes. Drag commits into order or use paired reorder controls, then choose how Git should replay them. Return to the active worktree’s rebase controls for edits, messages and conflicts.

- Check Interactive Rebase eligibility in History. Get guidance on the commit range or open Changes to review local edits before planning.

- Open History previews and prepare an amend faster by checking Git operation markers together for the current worktree.

- Open a movable resolver directly from Changes. Drag its Gtree header, switch unresolved files, browse reference versions in a 40/60 split with Result, and jump between conflict regions. Resolve Conflict saves and stages the selected file once the result is free of conflict markers or removal is confirmed. Continue remains a separate action. Operation details sit at the upper right, and the AI action stays disabled while the next file loads.
- Reopen an existing resolver on the selected conflict from Changes. Confirm before quitting with an unsaved result draft.

- See the active branch, incoming revision and unresolved count in the Changes operation banner, with a destructive Abort treatment in both Changes and History.

- Use the Amend Last Commit checkbox and inline preview in the Changes composer to amend the latest commit with a message, staged changes, or both.

- Pause new GitLab connections while account setup is being verified.

- Add a matching gutter between the collapsed navigation rail and the workspace panels.

- Walk through Gtree in order from the README, with new native Canopy screenshots for the workspace, Changes, Compare, interactive rebase, and conflict resolution.

## 0.7.1

- Preserve structured review answers split between the turn acknowledgement and completion, and retain specific provider errors when a later error is generic.

- Correct ChatGPT-authenticated automated review routing to the Codex inference endpoint. Verify the runtime provider route before sending any repository content.

- Recover complete automated-review results across Codex notification ordering and terminal turn payloads. Distinguish usage, model, provider and response failures with sanitized local diagnostics.

- Restore opening new local repositories with a native folder chooser that works independently of the macOS Open and Save Panel service, including path entry, multi-folder selection, and recoverable directory errors.

## 0.7.0

- Make AI reviews context-aware with the patch and bounded full committed after-file when available. Review the exact diff and supplemental source in a resizable consent sheet, with explicit coverage and omission information.

- Harden ChatGPT review transfers by verifying the signed Codex runtime, pinned provider endpoints and acknowledged tool-free sessions. Inspect the exact approved files and follow-up conversation before sending; filter additional credential formats and reject findings outside the admitted text.

- Remove the open-request-only resize bottleneck by laying out one set of review buttons. Show animated loading placeholders for cold review data, deliver files and discussions as each becomes available, and parse the selected diff off the UI thread. Keep line-review actions compact and accessible in narrow panels.

- Keep the Discussion and AI Review panels ready for instant local switching, virtualize grouped changed-file rows, and defer wrapped review diff reflow until resizing settles. Show open, resolved and private AI line markers with distinct icons.

- Preserve recently visited Open, Merged and Closed request lists and diffs, and show the verified file preview while discussions continue loading.

- Make the AI review inspector more responsive by indexing review anchors once, isolating diff updates from the AI composer, and preparing review context off the main thread.

- Show resolved review threads as compact, expandable checkmarked cards and omit empty comment activity entries while retaining review decisions and substantive messages.

- Keep review requests responsive by reusing recently loaded snapshots, coalescing repeated selections, preserving selected files, and refreshing discussions without downloading unchanged diffs.

- Add an explicit, revision-checked approval control, balance review toolbar actions, and present dismissible feedback without shrinking the file workspace.

- Prevent private AI line follow-ups from reusing findings or conversation history generated from a different approved code scope.

- Limit inline discussion cards to a readable width and expand the complete thread beneath the affected diff line.

- Restrict automated AI review and follow-up questions to open pull and merge requests, recheck the reviewed revision before sending, and show expandable private findings and line conversations directly in the diff.

- Simplify the diff preview header with a back arrow, file context and a revision badge while keeping the floating controls overlaid on the workspace.

- Use the same searchable, collapsible folder-based changed-file navigation in Compare, Reviews and commit history.

- Compare any two local or remote-tracking branches in a dedicated read-only workspace with commit divergence, changed files, and unified/split committed diffs.

- Choose source and target from the selected host’s published branches in a larger, searchable pull request composer with remote refresh and verified branch revisions.

- Present line discussions as rounded, softly translucent bubbles with emerald highlights, and refresh GitHub access on return from repository selection.

- Reduce unnecessary Keychain access while loading eligible hosting accounts and refreshing repository permissions; allow development builds to use a consistent trusted signing identity.

- Keep pane resizing responsive by coalescing relayouts, saving size preferences after dragging, and reusing split-diff layouts while panels move.

- Show review discussions directly beneath their code lines in unified and split views, enlarge the discussion inspector, tighten review selectors, and provide consistent pointing-hand feedback on interactive controls.

- Apply a thinner, darker native scrollbar thumb throughout workspace lists and previews, including pinned split-diff horizontal scrollbars, and match the Markdown scrollbar styling.

- Guide GitHub sign-in through verified account and repository-access stages, opening repository selection automatically when needed and rechecking access when Gtree regains focus.

- Sign in to GitHub using Gtree Desktop’s publisher registration and choose repository access through GitHub, without manually registering an application.

- Choose a ChatGPT review model from the connected Codex model catalog and confirm the selected model before sending a private review or question.

- Add a welcome workspace and global account and AI settings, with a shared ChatGPT connection status and provider-specific setup entry points.

- Show line discussion badges in unified and split review diffs, with a line-linked conversation preview and selected-line private AI review.

- Refine Reviews with translucent, independently resizable and collapsible islands, emerald controls, compact navigation, and a searchable changed-file list.

- Delete local or remote branches with confirmation, protected-branch checks, and verification of the branch revision.
- Configure GitHub and GitLab account connections through native settings with OAuth and macOS Keychain storage.
- Browse hosted change requests in a native Reviews workspace, inspect unified or split diffs, discuss individual lines, and submit reviews or merges. A local Canopy simulation lets users explore the workflow without a connected account.
- Connect a local Codex runtime signed in with ChatGPT for private AI review, conversation, editable request drafts, and selective publication of verified inline findings.

## 0.6.0

- Reclaim workspace space with compact repository tabs and a padded, translucent movable palette for Git actions and view controls. It starts near the top center and remembers its location across launches.
- Dismiss Quick Actions by clicking outside the popover or pressing Escape.
- Keep repository and sidebar navigation responsive with cached history, quiet refreshes, and stable native window material.
- Extend split diff columns to the bottom of the preview and keep both horizontal scrollbars at the viewport edge, including on long diffs.
- Use compact scrollbar styling across the history, file previews, and workspace lists.
- Make additions and deletions easier to distinguish with richer emerald and red diff highlights.
- Give full-file previews a rounded, softly translucent document surface and separate, fixed line-number gutter. Native selection and copying contain only source text.
- Add spring feedback and subtle emerald highlights to floating controls, plus a keyboard shortcut for the sidebar.
- Maintain native window translucency with a more translucent sidebar, darker working panels, and consistent material when the window is inactive.
- Resize the native terminal vertically, double-click its divider to reset, and retain its height preference between launches.

## 0.5.0

- Merge contiguous commits on the checked-out branch directly from the history graph, with a confirmation before rewriting history.
- Open an embedded native terminal from the repository toolbar or Command-J. Each repository keeps its own shell session, and existing branch worktrees are supported.
- Reopen recently visited repositories from the toolbar, File menu or welcome screen.
- Keep navigation and repository actions accessible when the sidebar collapses into a compact icon rail.
- Document the local release and independent feature branch process.
- Protect the clipboard against terminal escape-sequence requests, limit terminal links to web and email schemes, and prevent repository filesystem-monitor hooks from running during Gtree operations.
- Require local dependency, secret and source security scans before release review.

## 0.4.0

First GitHub source release of Gtree, a native macOS Git workspace.

- Multi-repository tabs, branch and tag navigation, commit graph and Git history.
- Working-tree and historical diffs with unified and split previews, line-level staging, unstaging and discard, and native text selection.
- Read-only exploration of committed branch contents, including folders, file search, binary previews and syntax-highlighted source.
- Rendered Markdown documentation with offline Mermaid diagrams, diagram zoom, tables, and repository-relative file links and images.
- Responsive charcoal and emerald workspace, resizable panels, accessibility labels and native window controls.
- Native Swift Testing integration suite, development and release guidelines, and local validation scripts.
- Align historical merge and rename diffs with their changed-file list.
- Bound source and diff previews, preserve valid Unicode, and reject unsupported or ambiguous file operations.
- Keep file previews and selections synchronized while navigating repositories and preserve new commit drafts during operations.
- Copy source and diff selections without display-only gutter text.
- Support branch creation before the first commit and preserve unusual UTF-8 path names.
- Enable Swift 6 language mode and align native callbacks with main-actor isolation.
- Add README screenshots using fictional Canopy data.
