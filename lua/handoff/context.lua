local M = {}

M.git = function(root, args, opts)
  local cmd = { "git", "-C", root }
  vim.list_extend(cmd, args)
  opts = vim.deepcopy(opts or {})
  local raw = opts.raw
  opts.raw = nil
  local result = vim.system(cmd, vim.tbl_extend("force", { text = true }, opts)):wait()
  if result.code ~= 0 then
    error(vim.trim(result.stderr or "Git command failed"))
  end
  return raw and (result.stdout or "") or vim.trim(result.stdout or "")
end

M.root = function(path)
  local dir = path and vim.fn.fnamemodify(path, ":h") or vim.fn.getcwd()
  local ok, root = pcall(M.git, dir, { "rev-parse", "--show-toplevel" })
  return ok and root or vim.fn.getcwd()
end

M.buffer = function(buf)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  if vim.b[buf].handoff_context then
    return vim.deepcopy(vim.b[buf].handoff_context)
  end
  local ref, context = require("handoff.diffview").reference_path(buf)
  if ref then
    context.reference_path = ref
    return context
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then
    error("Cannot create a Reference without a stable file path")
  end
  if vim.bo[buf].buftype ~= "" then
    error("Select a file buffer to create a Reference")
  end
  local root = M.root(name)
  local prefix = root:gsub("/$", "") .. "/"
  local path = name:sub(1, #prefix) == prefix and name:sub(#prefix + 1) or vim.fn.fnamemodify(name, ":.")
  return { root = root, path = path, reference_path = path, side = "working tree" }
end

M.current_root = function()
  local pinned = vim.b.handoff_root
  if pinned then
    return pinned
  end
  local ok, ctx = pcall(M.buffer, 0)
  if ok then
    return ctx.root
  end
  local lib = package.loaded["diffview.lib"]
  local view = lib and lib.get_current_view and lib.get_current_view()
  return view and view.adapter and view.adapter.ctx.toplevel or M.root()
end

M.capture = function(first, last)
  local ctx = M.buffer(0)
  first = first or vim.api.nvim_win_get_cursor(0)[1]
  last = last or first
  ctx.start_line, ctx.end_line = math.min(first, last), math.max(first, last)
  if ctx.start_line < 1 or ctx.end_line > vim.api.nvim_buf_line_count(0) then
    error("Review range is outside the file")
  end
  ctx.reference = ctx.reference_path .. ":" .. ctx.start_line
  if ctx.end_line ~= ctx.start_line then
    ctx.reference = ctx.reference .. ":" .. ctx.end_line
  end
  ctx.code = vim.api.nvim_buf_get_lines(0, ctx.start_line - 1, ctx.end_line, false)
  ctx.filetype = vim.bo.filetype
  return ctx
end

M.lines = function(entry)
  if entry.revision then
    local stage = entry.revision:match("^index%-stage%-(%d)$")
    local object = stage and (":" .. stage .. ":" .. entry.path) or (entry.revision .. ":" .. entry.path)
    local text = M.git(entry.root, { "show", object }, { raw = true })
    if text:sub(-1) == "\n" then
      text = text:sub(1, -2)
    end
    return vim.split(text, "\n", { plain = true })
  end
  local path = entry.path:match("^/") and entry.path or (entry.root .. "/" .. entry.path)
  local buf = vim.fn.bufnr(path)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  return vim.fn.readfile(path)
end

M.outdated = function(entry, baseline)
  -- A historical location can still exist in Git but belong to an older review.
  if
    entry.revision
    and not entry.revision:match("^index%-stage%-%d$")
    and entry.baseline
    and baseline
    and not vim.deep_equal(entry.baseline, baseline)
    and entry.revision ~= baseline.left
    and entry.revision ~= baseline.right
  then
    return true
  end
  local ok, lines = pcall(M.lines, entry)
  if not ok then
    return true
  end
  return not vim.deep_equal(entry.code, vim.list_slice(lines, entry.start_line, entry.end_line))
end

return M
