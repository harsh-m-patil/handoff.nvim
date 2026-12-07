local M = {}

-- Keep Diffview's internal file-model access isolated here. Buffer names are
-- virtual URIs, not filesystem paths (and git directories need not be .git).
M.reference_path = function(bufnr)
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if not name:match("^diffview://") then
    return nil
  end
  local lib = package.loaded["diffview.lib"]
  local rev_module = package.loaded["diffview.vcs.rev"]
  if lib and rev_module and name ~= "diffview://null" then
    for _, view in ipairs(lib.views) do
      local layout = view.cur_entry and view.cur_entry.layout
      for _, file in ipairs(layout and layout:files() or {}) do
        if file.bufnr == bufnr and not file.nulled and not file.binary then
          if file.rev.type == rev_module.RevType.COMMIT then
            return file.path .. "@" .. file.rev.commit,
              {
                root = file.adapter and file.adapter.ctx.toplevel or vim.fn.getcwd(),
                path = file.path,
                revision = file.rev.commit,
                side = file.symbol or "historical",
              }
          elseif file.rev.type == rev_module.RevType.STAGE then
            return file.path .. "@index-stage-" .. file.rev.stage,
              {
                root = file.adapter and file.adapter.ctx.toplevel or vim.fn.getcwd(),
                path = file.path,
                revision = "index-stage-" .. file.rev.stage,
                side = file.symbol or "index",
              }
          end
        end
      end
    end
  end
  error("Select a Diffview file pane with reviewable text, not a panel or empty pane")
end

M.open_revision = function(revision, root)
  local ok, diffview = pcall(require, "diffview")
  if not ok then
    error("Git review requires sindrets/diffview.nvim; install it alongside handoff.nvim")
  end
  local args = { revision }
  if root then
    table.insert(args, "-C=" .. root)
  end
  diffview.open(args)
end

M.open = function(base)
  if base ~= nil and (type(base) ~= "string" or base == "" or base:match("^%-") or base:find("%s")) then
    error("Review base must be a Git revision or revision range")
  end
  local revision = "HEAD"
  if base then
    revision = base:find("..", 1, true) and base or (base .. "...HEAD")
  end
  M.open_revision(revision)
  return revision
end

return M
