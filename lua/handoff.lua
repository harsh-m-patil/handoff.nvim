local M = {}
local store = require("handoff.store")
local context = require("handoff.context")
local namespace = vim.api.nvim_create_namespace("handoff_review_notes")

local function root()
  return context.current_root()
end

local function state(repo)
  return store.get(repo or root())
end

local function sorted(notes)
  local result = vim.deepcopy(notes)
  table.sort(result, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    if a.start_line ~= b.start_line then
      return a.start_line < b.start_line
    end
    if a.end_line ~= b.end_line then
      return a.end_line < b.end_line
    end
    return a.id < b.id
  end)
  return result
end

local function changed(repo)
  store.save(repo)
  M.refresh_review_note_ghost_text()
  local sidebar = package.loaded["handoff.sidebar"]
  if sidebar then
    sidebar.refresh()
  end
end

local function find(repo, id)
  for index, note in ipairs(state(repo).notes) do
    if note.id == id then
      return note, index
    end
  end
  error("Review Note no longer exists")
end

local function validate(text)
  if type(text) ~= "string" or vim.trim(text) == "" then
    error("Review Note must be a non-empty string")
  end
end

local function add(ctx, text)
  validate(text)
  local data = state(ctx.root)
  local note = vim.deepcopy(ctx)
  note.id, note.note, note.resolved = data.next_id, text, false
  note.baseline = vim.deepcopy(ctx.baseline or data.baseline)
  data.next_id = data.next_id + 1
  table.insert(data.notes, note)
  changed(ctx.root)
  local pending = 0
  for _, entry in ipairs(data.notes) do
    if not entry.resolved then
      pending = pending + 1
    end
  end
  vim.notify(string.format("Review Note added (%d pending)", pending))
  return { reference = note.reference, note = note.note, pending_count = pending }
end

M.setup = function(opts)
  store.setup(opts)
end

M.copy_reference = function(first, last)
  local reference = context.capture(first, last).reference
  vim.fn.setreg("+", reference)
  return reference
end

M.add_review_note = function(text, first, last)
  return add(context.capture(first, last), text)
end

local function composer(ctx, id, draft_key)
  local data = state(ctx.root)
  local key = draft_key or (id and ("edit:" .. id) or ctx.reference)
  local draft = data.drafts[key]
  if draft then
    ctx = draft.context
  end
  ctx.baseline = ctx.baseline or vim.deepcopy(data.baseline) or { expression = "File review" }
  local existing = id and find(ctx.root, id)
  return require("handoff.comment").open({
    context = ctx,
    text = draft and draft.text or (existing and existing.note or ""),
    editing = id ~= nil,
    on_change = function(text)
      data.drafts[key] = vim.trim(text) ~= "" and { context = ctx, text = text, note_id = id } or nil
      store.save(ctx.root)
      local sidebar = package.loaded["handoff.sidebar"]
      if sidebar then
        sidebar.refresh()
      end
    end,
    on_submit = function(text)
      validate(text)
      if id then
        local note = find(ctx.root, id)
        note.note = text
      else
        add(ctx, text)
      end
      data.drafts[key] = nil
      changed(ctx.root)
    end,
  })
end

M.prompt_review_note = function(first, last)
  if require("handoff.comment").focus() then
    return
  end
  return composer(context.capture(first, last))
end

M.edit_review_note = function(id, repo)
  if require("handoff.comment").focus() then
    return
  end
  repo = repo or root()
  if id then
    return composer(vim.deepcopy(find(repo, id)), id)
  end
  local ctx = context.capture()
  local matches = {}
  for _, note in ipairs(state(repo).notes) do
    if
      note.reference_path == ctx.reference_path
      and ctx.start_line >= note.start_line
      and ctx.start_line <= note.end_line
    then
      table.insert(matches, note)
    end
  end
  if #matches == 0 then
    vim.notify("No review comments on this line")
  elseif #matches == 1 then
    composer(vim.deepcopy(matches[1]), matches[1].id)
  else
    vim.ui.select(matches, {
      prompt = "Edit comment",
      format_item = function(note)
        return note.note:gsub("\n", " ")
      end,
    }, function(note)
      if note then
        composer(vim.deepcopy(note), note.id)
      end
    end)
  end
end

M.resume_draft = function(key, repo)
  repo = repo or root()
  local draft = state(repo).drafts[key]
  if draft then
    return composer(draft.context, draft.note_id, key)
  end
end

M.delete_draft = function(key, repo)
  repo = repo or root()
  state(repo).drafts[key] = nil
  changed(repo)
end

M.update_review_note = function(id, text, repo)
  validate(text)
  repo = repo or root()
  find(repo, id).note = text
  changed(repo)
end

M.toggle_resolved = function(id, repo)
  repo = repo or root()
  local note = find(repo, id)
  note.resolved = not note.resolved
  changed(repo)
end

M.delete_review_note = function(id, repo)
  repo = repo or root()
  local _, index = find(repo, id)
  table.remove(state(repo).notes, index)
  state(repo).drafts["edit:" .. id] = nil
  changed(repo)
end

M.list_review_notes = function(repo)
  return sorted(state(repo).notes)
end

M._list_review_notes = function()
  local result = {}
  for _, entry in ipairs(state().notes) do
    table.insert(result, { reference = entry.reference, note = entry.note })
  end
  return result
end

M.refresh_review_note_ghost_text = function(bufnr)
  local function render(buf)
    if not vim.api.nvim_buf_is_loaded(buf) then
      return
    end
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    local ok, ctx = pcall(context.buffer, buf)
    if not ok then
      return
    end
    local by_line = {}
    for _, note in ipairs(state(ctx.root).notes) do
      if not note.resolved and note.reference_path == ctx.reference_path then
        by_line[note.start_line] = by_line[note.start_line] or {}
        table.insert(by_line[note.start_line], note.note)
      end
    end
    for line, notes in pairs(by_line) do
      if line <= vim.api.nvim_buf_line_count(buf) then
        local preview = notes[1]:gsub("%s+", " ")
        if vim.fn.strchars(preview) > 40 then
          preview = vim.fn.strcharpart(preview, 0, 37) .. "..."
        end
        vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
          virt_text = { { #notes == 1 and preview or (#notes .. " notes"), "Comment" } },
          virt_text_pos = "eol",
        })
      end
    end
  end
  if bufnr ~= nil then
    render(bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr)
  else
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      render(buf)
    end
  end
end

local function plain_output(repo)
  local lines = {}
  for _, note in ipairs(sorted(state(repo).notes)) do
    if not note.resolved then
      table.insert(lines, note.reference .. " " .. note.note:gsub("\n", "\n  "))
    end
  end
  return table.concat(lines, "\n")
end

M.inspect_review_notes = function()
  local output = plain_output(root())
  vim.notify(output)
  return output
end

M.export_review_notes = function()
  local output = plain_output(root())
  vim.fn.setreg("+", output)
  return output
end

M.export_agent_review = function()
  local repo = root()
  local data = state(repo)
  local lines = {
    "# Code review feedback",
    "",
    "Address the unresolved comments below. Preserve unrelated edits. Explain each fix and the tests run.",
    "If a location is outdated, find the corresponding code before editing; do not assume its line numbers are current.",
    "",
    "Repository: " .. repo,
  }
  if data.baseline then
    table.insert(lines, "Review baseline: " .. data.baseline.expression)
    if data.baseline.left then
      table.insert(lines, "Base commit: " .. data.baseline.left)
    end
    if data.baseline.right then
      table.insert(lines, "Reviewed commit: " .. data.baseline.right)
    end
  end
  if data.checkpoint then
    table.insert(lines, "Iteration checkpoint: " .. data.checkpoint)
  end
  for _, note in ipairs(sorted(data.notes)) do
    if not note.resolved then
      vim.list_extend(lines, {
        "",
        "## " .. note.reference,
        "",
        "Side: " .. note.side .. (context.outdated(note, data.baseline) and " · OUTDATED location" or ""),
        "",
        note.note,
        "",
        "Captured code:",
      })
      if note.baseline then
        table.insert(lines, "Captured during review: " .. note.baseline.expression)
      end
      -- Indentation avoids fence injection from source code containing backticks.
      table.insert(lines, "")
      for _, line in ipairs(note.code) do
        table.insert(lines, "    " .. line)
      end
    end
  end
  local output = table.concat(lines, "\n")
  vim.fn.setreg("+", output)
  vim.notify("Agent-ready review copied to clipboard")
  return output
end

M.clear_review_notes = function()
  local repo = root()
  local data = state(repo)
  data.notes, data.drafts = {}, {}
  changed(repo)
end
M._clear_review_notes = M.clear_review_notes

M.review = function(base)
  local expression = require("handoff.diffview").open(base)
  local repo = root()
  local baseline = { expression = expression }
  local function rev(value)
    local ok, hash = pcall(context.git, repo, { "rev-parse", "--verify", value .. "^{commit}" })
    return ok and hash or nil
  end
  if not base then
    baseline.left = rev("HEAD")
  else
    local left, right = expression:match("^(.-)%.%.%.(.-)$")
    if left then
      local ok, hash = pcall(context.git, repo, { "merge-base", left, right })
      baseline.left = ok and hash or nil
      baseline.right = rev(right)
    else
      left, right = expression:match("^(.-)%.%.(.-)$")
      if left then
        baseline.left, baseline.right = rev(left), rev(right)
      end
    end
  end
  state(repo).baseline = baseline
  store.save(repo)
end

M.checkpoint = function()
  local repo = root()
  local commit = require("handoff.checkpoint").create(repo)
  state(repo).checkpoint = commit
  store.save(repo)
  vim.notify("Review checkpoint saved: " .. commit:sub(1, 11))
  return commit
end

M.review_iteration = function()
  local repo = root()
  local checkpoint = state(repo).checkpoint
  if not checkpoint then
    error("Create :HandoffCheckpoint before handing code to the agent")
  end
  require("handoff.diffview").open_revision(checkpoint, repo)
  state(repo).baseline = { expression = checkpoint .. " → working tree", left = checkpoint }
  store.save(repo)
end

M.open_review_notes = function()
  require("handoff.sidebar").open(root())
end

M.jump_to_note = function(note)
  if note.revision then
    local ok, lines = pcall(context.lines, note)
    if not ok then
      vim.notify(
        "Historical file is unavailable; captured code is still available in the comment editor",
        vim.log.levels.WARN
      )
      return
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_name(buf, "handoff-history://" .. buf .. "/" .. note.path)
    vim.b[buf].handoff_context = {
      root = note.root,
      path = note.path,
      reference_path = note.reference_path,
      revision = note.revision,
      side = note.side,
    }
    vim.bo[buf].modifiable = false
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_set_current_buf(buf)
  else
    local path = note.path:match("^/") and note.path or (note.root .. "/" .. note.path)
    if vim.fn.filereadable(path) == 0 and vim.fn.bufnr(path) == -1 then
      vim.notify("File no longer exists; edit the comment to view its captured code", vim.log.levels.WARN)
      return
    end
    vim.cmd.edit(vim.fn.fnameescape(path))
  end
  vim.api.nvim_win_set_cursor(0, { math.min(note.start_line, vim.api.nvim_buf_line_count(0)), 0 })
  if context.outdated(note, state(note.root).baseline) then
    vim.notify("Outdated comment: showing its original line, not a relocated match")
  end
end

return M
