# Git Lite

A Git-only Source Control sidebar for Pragtical, modeled on VS Code.

Requires `git` 2.23 or newer. Do not enable it together with the `scm` plugin;
set `config.plugins.scm = false`.

## Use

The sidebar shares the file tree's pane. Switch with the branch icon in the
toolbar, which shows the number of changed files. `Ctrl+Shift+G` opens Source
Control and focuses the commit message; press it again to return to the tree.

* Click a file to see its differences. The working tree side is editable.
* Hover a file or section to stage (`+`), unstage (`−`) or discard (`×`).
* `Ctrl+Return` in the message box commits the staged changes. With nothing
  staged, it offers to commit everything.
* `Escape` returns to the editor.
* Click the branch name to switch branches, or type a new name to create one.
* **Sync** pulls and then pushes. **Publish** pushes a branch with no upstream.
  **Cancel** stops a running operation.

The branch and sync state are also on the status bar. `git:fetch`, `git:pull`
and `git:push` are available from the command palette.

### History

Open the **History** section, or run `git:show-history`, for the commit graph of
all branches. Click a commit to list its files, and a file to compare it with
the commit's first parent. Hover a commit to see its details and copy its hash.
**Load more** reads another 100 commits.

Right-click a commit to check it out, create a branch there, cherry-pick or
revert it, or copy its hash or subject. A merge commit is picked or reverted
relative to its first parent. Changed files have a right-click menu too.

For the history of one file, following renames, use **File History** in the
context menu of the editor, the file tree or a changed file, or run
`git:file-history`. Click a commit to see what it did to the file, and `×` on
the header to return to all commits.

### Tags

The **Tags** section lists tags, newest first. `+` on its header tags the
current commit, and **Create Tag Here** on a commit of the history tags that
one. A message makes the tag annotated. Click a tag to see the files of its
commit. A tag can be pushed, checked out, deleted, or deleted on the remote,
which is `origin` if there are several.

### Remotes

The **Remotes** section lists the remotes; `+` on its header adds one. Each can
be fetched or removed, and its context menu edits the URL or the name.
**Publish** asks for a remote first if there is none.

The file tree shows the status of each file, and colors the folders that
contain changes.

### Stashes

Press **Stash** on the **Changes** header to stash everything, untracked files
included. `git:stash` leaves untracked files alone. Stashes are listed in their
own section, where you can look at their files and **Apply**, **Pop** or drop
them. If local changes keep you from switching branches, the plugin offers to
stash them, or to carry them over.

### Blame

The line under the cursor shows who last changed it, also while the file has
unsaved edits. **Show Commit of This Line** in the context menu, or
`git:show-line-commit`, opens that change. `Ctrl+Alt+B` turns the annotation off
for the session; the `blame` setting turns it off for good.

### Conflicts

Files with conflicts are listed under **Merge Changes**. In the editor, each
conflict is highlighted and offers **Accept Current**, **Accept Incoming** and
**Accept Both**; the same actions are in the context menu and command palette,
along with `git:next-conflict` and `git:previous-conflict`. Accepting can be
undone until you save.

Save the file, then press `+` to mark it resolved. Finish a merge with the
commit button. For a rebase, cherry-pick or revert, use **Continue**, **Skip**
or **Abort** under the commit button.

During a rebase, "current" is the branch you are rebasing onto and "incoming"
is your own commit.

### Staging lines

In a diff or in an ordinary editor, put the cursor in a change to act on the
whole change, or select lines to act on only those:

| Action | Keys |
| --- | --- |
| Stage | `Ctrl+Alt+S` |
| Unstage (staged diff) | `Ctrl+Alt+U` |
| Revert to the index | `Ctrl+Alt+Z` |

The same actions are in the context menu. In a diff, the `<` arrow beside a
change stages it, and `>` reverts it in the editor, which you can undo until
you save. In a staged diff both arrows unstage.

Staging does not modify your file. It takes what the editor shows, including
unsaved edits. It needs a UTF-8 text file.

Changed lines are marked in the gutter as you type, compared with the index:
green for added, yellow for modified and red where lines were removed.

Discarding restores a file from the index, so staged changes are kept.
Discarding an untracked file deletes it permanently. Both ask for confirmation.

Git cannot ask for passwords in a terminal. Use a credential helper for HTTPS
or an SSH agent.

## Settings

`config.plugins["git-lite"]` accepts `position` (`"explorer"` or `"right"`), `visible`,
`gutter`, `blame`, `tree_colors`, `size`, `git_path` and `refresh_interval`.
