local M = {}
local active

M.focus = function()
  if active and vim.api.nvim_win_is_valid(active) then
    vim.api.nvim_set_current_win(active)
    return true
  end
  return false
end

M.open = function(opts)
  if M.focus() then
    return
  end
  local source = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_create_buf(false, true)
  local preview = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "handoff-comment://" .. buf)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.b[buf].handoff_root = opts.context.root
  vim.bo[preview].bufhidden = "wipe"
  -- Keep source text unmodified so line-number prefixes cannot confuse parsers.
  local lines = vim.list_slice(opts.context.code, 1, 5)
  vim.api.nvim_buf_set_lines(preview, 0, -1, false, lines)
  local filetype = opts.context.filetype
  if not filetype or filetype == "" then
    filetype = vim.filetype.match({ filename = opts.context.path }) or ""
  end
  vim.bo[preview].filetype = filetype
  vim.bo[preview].syntax = filetype
  local language = vim.treesitter.language.get_lang(filetype)
  if language then
    pcall(vim.treesitter.start, preview, language)
  end
  vim.bo[preview].modifiable = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(opts.text or "", "\n", { plain = true }))
  vim.bo[buf].modified = false

  local function geometry()
    local width = math.max(1, math.min(88, vim.o.columns - 4))
    local available = math.max(2, vim.o.lines - 8)
    local ph = math.max(1, math.min(#lines, math.floor(available / 3)))
    local height = math.max(1, math.min(10, available - ph))
    local row = math.max(0, math.floor((vim.o.lines - height - ph - 4) / 2))
    local col = math.max(0, math.floor((vim.o.columns - width - 2) / 2))
    return { relative = "editor", width = width, height = ph, row = row, col = col }, {
      relative = "editor",
      width = width,
      height = height,
      row = row + ph + 2,
      col = col,
    }
  end
  local pconfig, config = geometry()
  local label = opts.context.reference .. " · " .. (opts.context.side or "working tree")
  if #opts.context.code > #lines then
    label = label .. " · +" .. (#opts.context.code - #lines) .. " lines"
  end
  pconfig.style, pconfig.border = "minimal", "rounded"
  pconfig.title = " " .. vim.fn.strcharpart(label, 0, math.max(1, pconfig.width - 4)) .. " "
  pconfig.focusable = false
  config.style, config.border = "minimal", "rounded"
  config.title = opts.editing and " Edit comment " or " Add comment "
  config.footer = " :w / ZZ submit · :q keep draft "
  local context_win = vim.api.nvim_open_win(preview, false, pconfig)
  vim.wo[context_win].number = true
  vim.wo[context_win].statuscolumn = "%{v:lnum + " .. (opts.context.start_line - 1) .. "} │ "
  local win = vim.api.nvim_open_win(buf, true, config)
  active = win
  vim.wo[win].wrap, vim.wo[win].linebreak = true, true
  local group = vim.api.nvim_create_augroup("HandoffComment" .. buf, { clear = true })
  local finished = false
  local function text()
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end
  local function persist()
    if not finished and vim.api.nvim_buf_is_valid(buf) then
      opts.on_change(text())
      -- The draft is already saved; :q should not produce an unsaved-buffer warning.
      vim.bo[buf].modified = false
    end
  end
  local function close(already_closed)
    if finished then
      return
    end
    persist()
    finished, active = true, nil
    vim.api.nvim_del_augroup_by_id(group)
    vim.cmd.stopinsert()
    if not already_closed and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if vim.api.nvim_win_is_valid(context_win) then
      vim.api.nvim_win_close(context_win, true)
    end
    if vim.api.nvim_win_is_valid(source) then
      vim.api.nvim_set_current_win(source)
    end
  end
  local function submit()
    local value = vim.trim(text())
    if value == "" then
      vim.notify("Write a comment before submitting", vim.log.levels.WARN)
      return
    end
    local ok, err = pcall(opts.on_submit, value)
    if not ok then
      vim.notify(tostring(err), vim.log.levels.ERROR)
      return
    end
    -- Do not re-create the draft cleared by on_submit.
    opts.on_change = function() end
    close(false)
  end
  vim.api.nvim_create_autocmd("BufWriteCmd", { group = group, buffer = buf, callback = submit })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave", "BufLeave" }, {
    group = group,
    buffer = buf,
    callback = persist,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = persist })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(win),
    callback = function()
      close(true)
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      local p, c = geometry()
      vim.api.nvim_win_set_config(context_win, p)
      vim.api.nvim_win_set_config(win, c)
    end,
  })
  vim.keymap.set("n", "ZZ", submit, { buffer = buf, desc = "Submit review comment" })
  vim.keymap.set("n", "q", function()
    close(false)
  end, { buffer = buf, desc = "Close and keep draft" })
  vim.cmd.startinsert()
  return buf, win
end

return M
