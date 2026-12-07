# handoff.nvim

> Early development. Requires Neovim 0.10+ and Git; the `vim.pack` example requires a Neovim version with `vim.pack`.

Review AI-generated changes in Neovim, leave comments, and hand actionable feedback back to your agent. Optional [Diffview.nvim](https://github.com/sindrets/diffview.nvim) integration provides working-tree and branch diffs.

## Setup

```lua
vim.pack.add({
  "https://github.com/sindrets/diffview.nvim",
  "https://github.com/harsh-m-patil/handoff.nvim",
})
require("handoff").setup()

vim.keymap.set("n", "<leader>rc", "<cmd>HandoffReview<CR>", { desc = "Review code changes" })
vim.keymap.set("n", "<leader>ra", "<cmd>HandoffAddReviewNote<CR>", { desc = "Add review comment" })
vim.keymap.set("x", "<leader>ra", ":HandoffAddReviewNote<CR>", { desc = "Comment on selection" })
vim.keymap.set("n", "<leader>ri", "<cmd>HandoffEditReviewNote<CR>", { desc = "Edit review comment" })
vim.keymap.set("n", "<leader>rr", "<cmd>HandoffReviewNotes<CR>", { desc = "Review comments sidebar" })
vim.keymap.set("n", "<leader>re", "<cmd>HandoffExportAgentReview<CR>", { desc = "Export agent feedback" })
vim.keymap.set("n", "<leader>rk", "<cmd>HandoffCheckpoint<CR>", { desc = "Checkpoint reviewed code" })
vim.keymap.set("n", "<leader>rn", "<cmd>HandoffReviewIteration<CR>", { desc = "Review next iteration" })
```

No mappings are installed globally by the plugin itself. Diffview configuration is left untouched.

## Review loop

1. Save your files and run `:HandoffReview` for all staged + unstaged changes against HEAD, or `:HandoffReview origin/main` for committed changes from the merge base. Explicit ranges such as `HEAD~2..HEAD` also work.
2. Use Diffview's file panel, `Tab` / `Shift-Tab` for files, and `]c` / `[c` for hunks. `g?` shows its pane-specific bindings.
3. Add comments with `:HandoffAddReviewNote`, including visual line ranges and deleted lines in the old pane.
4. Open `:HandoffReviewNotes` to edit, resolve, delete, or jump to comments.
5. Save all files, then run `:HandoffCheckpoint` **before** the agent edits again.
6. Run `:HandoffExportAgentReview` and paste the clipboard into your agent.
7. After the agent finishes, save files and run `:HandoffReviewIteration`. This compares the working tree against your explicit checkpoint, retaining unresolved comments.
8. Resolve addressed comments and create a new checkpoint when ready for another round. `:DiffviewClose` closes a diff view.

Working-tree reviews include your changes as well as the agent's; Handoff does not infer edit authorship. Branch reviews do not include uncommitted edits.

## Comment editor

The floating editor shows the file/range, diff-side label, and up to five syntax-highlighted lines of context, with original line numbers in the gutter and an omitted-line count for larger selections. It uses the source filetype, Treesitter when a parser is available, and Vim syntax as a fallback. The comment itself supports multiline Markdown.

- Type normally in Insert mode; `Esc` returns to Normal mode.
- **`:w` or `ZZ` submits** and returns focus to the source window. There is no Ctrl-S mapping.
- **`:q` or Normal-mode `q` closes**, retaining a draft. Closing the window or exiting Neovim also retains the draft.
- Empty submissions stay open and do not add a comment.
- Drafts resume when you comment on the same reference, or via the sidebar.
- `:HandoffEditReviewNote` edits comments covering the cursor line, offering a picker if several match.

References and selected code are captured when the editor opens, not when it submits. Editing an existing comment does not change its anchor. Scripted use remains available: `:HandoffAddReviewNote Explain this condition` adds immediately without a modal.

## Review sidebar

`:HandoffReviewNotes` groups comments and drafts by file and displays open, resolved, draft, and outdated status.

| Key | Action |
| --- | --- |
| `Enter` | Jump to the original file/revision; resume a draft |
| `e` | Edit comment / resume draft |
| `r` | Toggle resolved |
| `d` | Delete comment or draft, with confirmation |
| `E` | Export unresolved comments for the agent |
| `R` | Refresh outdated status |
| `q` | Close sidebar |

A location is outdated when its captured lines differ from the referenced content, the file is unavailable, or its historical commit belongs to an older review baseline rather than either side of the current review. Line numbers are **not automatically relocated**. Historical references remain tied to their original commit, not silently compared as working-tree line numbers. Historical jumps open a read-only buffer. When a file is unavailable, its captured code remains in the comment editor and export.

## Export formats

- `:HandoffExportAgentReview`: Markdown with instructions, repository, review baseline/commit IDs when available, iteration checkpoint, unresolved comments, diff-side labels, outdated warnings, and captured code. It does not create or advance a checkpoint.
- `:HandoffExportReviewNotes`: compact plain text for backward compatibility (`path:line comment`), with multiline continuation lines indented. Resolved comments are omitted.
- `:HandoffCopyReference`: copy only the cursor/selected line reference.
- `:HandoffInspectReviewNotes`: display compact unresolved comments through `vim.notify`.

Exports are sorted by file and line and never clear comments. Historical references use `path@<full-commit>:line`; index buffers use `path@index-stage-0:line`. Ranges use `:start:end`. Historical and current-file comments do not share inline markers. Pending comments show truncated inline previews, or a count for multiple comments on the same start line.

## Persistence and privacy

Comments, captured code, drafts, baseline metadata, and checkpoint IDs are saved under `stdpath("state")/handoff/`, keyed by repository/worktree root. Outside Git, the working directory is the scope. They are stored as local, unencrypted JSON with owner-only file permissions. Do not include secrets in comments/code selections you do not want stored or exported.

```lua
require("handoff").setup({
  persistence = true, -- default; false keeps notes/drafts in memory only
  -- data_dir = "/custom/state/directory",
})
```

`:HandoffClearReviewNotes` clears comments **and drafts in the current repository**, retaining its review baseline/checkpoint. Reopening a review does not clear notes. Concurrent editors do not merge changes: a changed on-disk state causes a save error rather than knowingly overwriting it. Restart to load the other instance's state. Corrupt state is left intact with an error identifying the file.

### Checkpoints

A checkpoint writes Git objects and updates a local `refs/handoff/<worktree-hash>` ref using a **temporary index**. It includes tracked changes, deletions, and non-ignored untracked files. It does not change HEAD, branches, working files, or the real staging area. Unsaved file buffers are rejected. A repository with an existing HEAD commit is required.

Checkpoints are explicit, not automatic. Review `.gitignore` first: non-ignored secrets can be stored in Git objects. Ignored files and uncommitted contents inside submodules are not captured. Each new checkpoint replaces the previous comparison baseline. These refs are not pushed by a normal branch push, but operations such as `git push --mirror` include them. Deleting notes does not remove Git objects or checkpoint refs.

## Lua API

```lua
local handoff = require("handoff")
handoff.review()                       -- or review("origin/main")
handoff.prompt_review_note(2, 5)        -- optional range; returns composer buffer/window
handoff.add_review_note("Comment", 2, 5)
handoff.edit_review_note()              -- cursor location; or (note_id, repository_root)
handoff.open_review_notes()
handoff.list_review_notes()             -- copies, including IDs and captured context
handoff.update_review_note(id, "Text")
handoff.toggle_resolved(id)
handoff.delete_review_note(id)
handoff.export_agent_review()
handoff.export_review_notes()          -- legacy compact format
handoff.copy_reference(2, 5)
handoff.inspect_review_notes()
handoff.clear_review_notes()
handoff.checkpoint()
handoff.review_iteration()
```

Diffview is optional for notes and exports, but required for diff views. Historical-buffer resolution uses Diffview's internal file model, isolated in `lua/handoff/diffview.lua`.

## Tests

Run `make test`. The suite uses Plenary, temporary repositories, and isolated state directories; it does not write review data into your normal state directory.
