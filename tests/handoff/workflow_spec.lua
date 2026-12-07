local handoff = require("handoff")
local context = require("handoff.context")
local store = require("handoff.store")
local original_cwd = vim.fn.getcwd()

describe("review workflow", function()
  local repo, storage, old_buffers
  local function git(...)
    return context.git(repo, { ... })
  end
  local function file(name, lines)
    vim.fn.writefile(lines, repo .. "/" .. name)
  end
  before_each(function()
    repo, storage = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(repo, "p")
    vim.fn.mkdir(storage, "p")
    old_buffers = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      old_buffers[buf] = true
    end
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    file("code.lua", { "  first", "second", "third" })
    git("add", ".")
    git("commit", "-qm", "initial")
    vim.cmd.cd(repo)
    handoff.setup({ persistence = true, data_dir = storage })
    vim.cmd.edit(repo .. "/code.lua")
  end)
  after_each(function()
    vim.cmd.stopinsert()
    vim.cmd("silent! only!")
    vim.cmd.enew({ bang = true })
    old_buffers[vim.api.nvim_get_current_buf()] = true
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if not old_buffers[buf] then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
    vim.cmd.cd(original_cwd)
    handoff.setup({ persistence = false })
    vim.fn.delete(repo, "rf")
    vim.fn.delete(storage, "rf")
  end)

  it("persists comments and drafts, then resumes after a fresh load", function()
    handoff.add_review_note("Remember this", 1, 2)
    local buf, win = handoff.prompt_review_note(3, 3)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Draft", "second paragraph" })
    vim.api.nvim_win_close(win, true)
    handoff.setup({ persistence = false })
    handoff.setup({ persistence = true })
    assert.are.equal("Remember this", handoff.list_review_notes()[1].note)
    local resumed = handoff.prompt_review_note(3, 3)
    assert.are.same({ "Draft", "second paragraph" }, vim.api.nvim_buf_get_lines(resumed, 0, -1, false))
    vim.cmd.write()
    assert.are.equal(2, #handoff.list_review_notes())
    assert.are.same({}, store.get(repo).drafts)
  end)

  it("highlights unmodified source text with original line numbers and Vim submit bindings", function()
    vim.bo.filetype = "lua"
    local buf, win = handoff.prompt_review_note(2, 3)
    local preview, preview_win
    for _, candidate in ipairs(vim.api.nvim_list_wins()) do
      local candidate_buf = vim.api.nvim_win_get_buf(candidate)
      if candidate ~= win and vim.api.nvim_win_get_config(candidate).relative == "editor" then
        preview, preview_win = candidate_buf, candidate
      end
    end
    assert.is_not_nil(preview)
    assert.are.equal("lua", vim.bo[preview].filetype)
    assert.are.equal("lua", vim.bo[preview].syntax)
    assert.are.same({ "second", "third" }, vim.api.nvim_buf_get_lines(preview, 0, -1, false))
    assert.is_false(vim.bo[preview].modifiable)
    assert.are.equal("%{v:lnum + 1} │ ", vim.wo[preview_win].statuscolumn)
    assert.are.equal("", vim.fn.maparg("<C-s>", "n"))
    assert.are.equal("", vim.fn.maparg("<Esc>", "i"))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Via ZZ" })
    vim.fn.maparg("ZZ", "n", false, true).callback()
    assert.are.equal("Via ZZ", handoff.list_review_notes()[1].note)
    assert.is_false(vim.api.nvim_win_is_valid(win))
    assert.is_false(vim.api.nvim_win_is_valid(preview_win))
  end)

  it("keeps the captured range when source changes and fits a small resized editor", function()
    local columns, rows = vim.o.columns, vim.o.lines
    local source = vim.api.nvim_get_current_buf()
    vim.o.columns, vim.o.lines = 30, 14
    local buf, win = handoff.prompt_review_note(2, 3)
    vim.api.nvim_buf_set_lines(source, 1, 3, false, { "changed", "elsewhere" })
    vim.o.columns, vim.o.lines = 24, 12
    vim.api.nvim_exec_autocmds("VimResized", {})
    local config = vim.api.nvim_win_get_config(win)
    assert.is_true(config.width <= 20)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Frozen context" })
    vim.cmd.write()
    vim.o.columns, vim.o.lines = columns, rows
    local note = handoff.list_review_notes()[1]
    assert.are.same({ "second", "third" }, note.code)
    assert.are.equal("code.lua:2:3", note.reference)
    assert.is_true(context.outdated(note))
  end)

  it("edits a comment without changing its code anchor, resolves and deletes", function()
    handoff.add_review_note("Before", 2, 2)
    local first = handoff.list_review_notes()[1]
    local buf = handoff.edit_review_note(first.id)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "After", "Details" })
    vim.cmd.write()
    local updated = handoff.list_review_notes()[1]
    assert.are.equal(first.reference, updated.reference)
    assert.are.same(first.code, updated.code)
    assert.are.equal("After\nDetails", updated.note)
    handoff.toggle_resolved(first.id)
    assert.are.equal("", handoff.export_review_notes())
    handoff.toggle_resolved(first.id)
    assert.matches("After", handoff.export_review_notes())
    handoff.delete_review_note(first.id)
    assert.are.same({}, handoff.list_review_notes())
  end)

  it("flags changed and missing locations and exports only unresolved notes with code", function()
    handoff.add_review_note("Fix first", 1, 1)
    handoff.add_review_note("Already fixed", 2, 2)
    local notes = handoff.list_review_notes()
    assert.is_false(context.outdated(notes[1]))
    handoff.toggle_resolved(notes[2].id)
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "changed" })
    assert.is_true(context.outdated(notes[1]))
    local output = handoff.export_agent_review()
    assert.matches("OUTDATED", output)
    assert.matches("Fix first", output)
    assert.matches("      first", output)
    assert.is_nil(output:find("Already fixed", 1, true))
    assert.are.equal(output, vim.fn.getreg("+"))
  end)

  it("scopes notes to repositories and does not reuse equal relative paths", function()
    handoff.add_review_note("Repo one", 1, 1)
    local other = repo .. "/nested"
    vim.fn.mkdir(other, "p")
    context.git(other, { "init", "-q" })
    vim.fn.writefile({ "one" }, other .. "/code.lua")
    vim.cmd.edit(other .. "/code.lua")
    assert.are.same({}, handoff.list_review_notes())
    handoff.add_review_note("Repo two", 1, 1)
    vim.cmd.edit(repo .. "/code.lua")
    assert.are.equal("Repo one", handoff.list_review_notes()[1].note)
  end)

  it("shows grouped comments and drafts in the sidebar and resolves via its mapping", function()
    handoff.add_review_note("Sidebar comment", 2, 2)
    local buf, win = handoff.prompt_review_note(3, 3)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Sidebar draft" })
    vim.api.nvim_win_close(win, true)
    handoff.open_review_notes()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    assert.are.equal("code.lua", lines[5])
    assert.matches("open", lines[6])
    assert.matches("draft", lines[7])
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    vim.fn.maparg("r", "n", false, true).callback()
    assert.is_true(handoff.list_review_notes()[1].resolved)
    vim.fn.maparg("<CR>", "n", false, true).callback()
    assert.are.equal(repo .. "/code.lua", vim.api.nvim_buf_get_name(0))
    assert.are.equal(2, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it("checkpoints staged, unstaged, deleted and untracked files without touching index or HEAD", function()
    handoff.add_review_note("Keep across iterations", 1, 1)
    file("removed.txt", { "delete me" })
    git("add", "removed.txt")
    git("commit", "-qm", "add file to delete")
    vim.fn.delete(repo .. "/removed.txt")
    file("code.lua", { "staged" })
    git("add", "code.lua")
    file("code.lua", { "unstaged" })
    file("new file.txt", { "new" })
    file(".gitignore", { "secret.txt" })
    file("secret.txt", { "ignored" })
    vim.cmd("edit!")
    local head, index, status = git("rev-parse", "HEAD"), git("write-tree"), git("status", "--porcelain")
    local checkpoint = handoff.checkpoint()
    assert.are.equal("unstaged", git("show", checkpoint .. ":code.lua"))
    assert.are.equal("new", git("show", checkpoint .. ":new file.txt"))
    assert.is_false(pcall(git, "show", checkpoint .. ":secret.txt"))
    assert.is_false(pcall(git, "show", checkpoint .. ":removed.txt"))
    assert.are.equal(head, git("rev-parse", "HEAD"))
    assert.are.equal(index, git("write-tree"))
    assert.are.equal(status, git("status", "--porcelain"))
    local saved = package.loaded.diffview
    local args
    package.loaded.diffview = {
      open = function(value)
        args = value
      end,
    }
    handoff.review_iteration()
    package.loaded.diffview = saved
    assert.are.same({ checkpoint, "-C=" .. repo }, args)
    assert.are.equal("Keep across iterations", handoff.list_review_notes()[1].note)
    assert.matches("OUTDATED", handoff.export_agent_review())
  end)

  it("refuses checkpoints with unsaved working buffers", function()
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "unsaved" })
    local ok, err = pcall(handoff.checkpoint)
    assert.is_false(ok)
    assert.matches("Save modified files", err)
    assert.is_nil(store.get(repo).checkpoint)
  end)

  it("keeps historical whitespace and compares against the captured revision", function()
    local commit = git("rev-parse", "HEAD")
    local entry =
      { root = repo, path = "code.lua", revision = commit, start_line = 1, end_line = 1, code = { "  first" } }
    assert.are.equal("  first", context.lines(entry)[1])
    assert.is_false(context.outdated(entry))
    entry.baseline = { expression = "old...HEAD", right = commit }
    assert.is_true(context.outdated(entry, { expression = "new...HEAD", left = "newbase", right = "newhead" }))
    assert.is_false(context.outdated(entry, { expression = "old..new", left = commit, right = "newhead" }))
  end)

  it("preserves corrupt or externally modified state instead of overwriting it", function()
    handoff.add_review_note("Original", 1, 1)
    local path = storage .. "/" .. vim.fn.sha256(repo) .. ".json"
    vim.fn.writefile({ "broken" }, path)
    assert.is_false(pcall(store.save, repo))
    assert.are.same({ "broken" }, vim.fn.readfile(path))
    handoff.setup({ persistence = false })
    handoff.setup({ persistence = true })
    assert.is_false(pcall(store.get, repo))
  end)
end)
