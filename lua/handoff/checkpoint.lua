local M = {}
local context = require("handoff.context")

-- A private temporary index leaves the user's index and working tree untouched.
M.create = function(root)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].modified and name:sub(1, #root + 1) == root .. "/" then
      error("Save modified files before creating a review checkpoint")
    end
  end
  local index = vim.fn.tempname()
  local env = { GIT_INDEX_FILE = index }
  local function git(args, extra)
    return context.git(root, args, vim.tbl_extend("force", { env = env }, extra or {}))
  end
  local ok, commit = pcall(function()
    local head = context.git(root, { "rev-parse", "--verify", "HEAD" })
    git({ "read-tree", head })
    git({ "add", "-A", "--", "." })
    local tree = git({ "write-tree" })
    local hash = git({
      "-c",
      "user.name=Handoff",
      "-c",
      "user.email=handoff@localhost",
      "commit-tree",
      tree,
      "-p",
      head,
      "-m",
      "Handoff review checkpoint",
    })
    context.git(root, { "update-ref", "refs/handoff/" .. vim.fn.sha256(root):sub(1, 16), hash })
    return hash
  end)
  vim.fn.delete(index)
  vim.fn.delete(index .. ".lock")
  if not ok then
    error(commit)
  end
  return commit
end

return M
