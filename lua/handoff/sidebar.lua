local M = {}
local panels = {}
local store = require("handoff.store")
local context = require("handoff.context")

local function render(panel)
  if not vim.api.nvim_buf_is_valid(panel.buf) then
    return
  end
  local handoff = require("handoff")
  local rows =
    { " Review comments", " Enter jump · e edit · r resolve", " d delete · E export · R refresh · q close", "" }
  local entries = handoff.list_review_notes(panel.root)
  for key, draft in pairs(store.get(panel.root).drafts) do
    local entry = vim.deepcopy(draft.context)
    entry.draft_key, entry.note = key, draft.text
    table.insert(entries, entry)
  end
  table.sort(entries, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    if a.start_line ~= b.start_line then
      return a.start_line < b.start_line
    end
    return tostring(a.draft_key or a.id) < tostring(b.draft_key or b.id)
  end)
  panel.rows = {}
  local previous
  for _, note in ipairs(entries) do
    if note.path ~= previous then
      table.insert(rows, note.path)
      previous = note.path
    end
    local status = note.draft_key and "draft" or (note.resolved and "resolved" or "open")
    if context.outdated(note, store.get(panel.root).baseline) then
      status = status .. ", outdated"
    end
    local preview = vim.fn.strcharpart(note.note:gsub("%s+", " "), 0, 100)
    table.insert(rows, string.format("  %d [%s] %s", note.start_line, status, preview))
    panel.rows[#rows] = note
  end
  if #entries == 0 then
    table.insert(rows, " No comments yet. Use :HandoffAddReviewNote.")
  end
  vim.bo[panel.buf].modifiable = true
  vim.api.nvim_buf_set_lines(panel.buf, 0, -1, false, rows)
  vim.bo[panel.buf].modifiable = false
end

M.refresh = function()
  for buf, panel in pairs(panels) do
    if vim.api.nvim_buf_is_valid(buf) then
      render(panel)
    else
      panels[buf] = nil
    end
  end
end

M.open = function(root)
  for _, panel in pairs(panels) do
    if panel.root == root and vim.api.nvim_win_is_valid(panel.win) then
      vim.api.nvim_set_current_win(panel.win)
      render(panel)
      return
    end
  end
  local source = vim.api.nvim_get_current_win()
  vim.cmd("botright 48vnew")
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_name(buf, "handoff-review://" .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden = "nofile", "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "handoff-review"
  vim.b[buf].handoff_root = root
  vim.wo[win].wrap, vim.wo[win].number, vim.wo[win].relativenumber = false, false, false
  local panel = { root = root, buf = buf, win = win, source = source }
  panels[buf] = panel
  local handoff = require("handoff")
  local function selected()
    return panel.rows[vim.api.nvim_win_get_cursor(win)[1]]
  end
  local function map(key, desc, action)
    vim.keymap.set("n", key, action, { buffer = buf, desc = desc })
  end
  map("e", "Edit comment or resume draft", function()
    local note = selected()
    if not note then
      return
    end
    if note.draft_key then
      handoff.resume_draft(note.draft_key, root)
    else
      handoff.edit_review_note(note.id, root)
    end
  end)
  map("<CR>", "Jump to comment", function()
    local note = selected()
    if not note then
      return
    end
    if note.draft_key then
      handoff.resume_draft(note.draft_key, root)
      return
    end
    if vim.api.nvim_win_is_valid(source) then
      vim.api.nvim_set_current_win(source)
    else
      vim.cmd("leftabove vnew")
      source = vim.api.nvim_get_current_win()
    end
    handoff.jump_to_note(note)
  end)
  map("r", "Toggle resolved", function()
    local note = selected()
    if note and not note.draft_key then
      handoff.toggle_resolved(note.id, root)
    end
  end)
  map("d", "Delete comment or draft", function()
    local note = selected()
    if not note then
      return
    end
    vim.ui.select({ "Keep", "Delete" }, { prompt = "Delete this comment/draft?" }, function(choice)
      if choice ~= "Delete" then
        return
      end
      if note.draft_key then
        handoff.delete_draft(note.draft_key, root)
      else
        handoff.delete_review_note(note.id, root)
      end
    end)
  end)
  map("E", "Export agent-ready review", handoff.export_agent_review)
  map("R", "Refresh outdated status", function()
    render(panel)
  end)
  map("q", "Close review sidebar", function()
    vim.api.nvim_win_close(win, true)
  end)
  vim.api.nvim_create_autocmd("BufEnter", {
    buffer = buf,
    callback = function()
      render(panel)
    end,
  })
  render(panel)
end

return M
