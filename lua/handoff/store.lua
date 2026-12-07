local M = {}
local cache = {}
local options = { persistence = true }

M.setup = function(opts)
  local next_options = vim.tbl_extend("force", options, opts or {})
  if not vim.deep_equal(options, next_options) then
    options = next_options
    cache = {}
  end
end

local function filename(root)
  return (options.data_dir or (vim.fn.stdpath("state") .. "/handoff")) .. "/" .. vim.fn.sha256(root) .. ".json"
end

local function read(path)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  return table.concat(vim.fn.readfile(path), "\n")
end

M.get = function(root)
  if cache[root] then
    return cache[root].data
  end
  local raw = options.persistence and read(filename(root)) or nil
  local data = { version = 1, root = root, notes = {}, drafts = {}, next_id = 1 }
  if raw then
    local ok, decoded = pcall(vim.json.decode, raw)
    if
      not ok
      or type(decoded) ~= "table"
      or decoded.version ~= 1
      or decoded.root ~= root
      or type(decoded.notes) ~= "table"
      or type(decoded.drafts) ~= "table"
      or type(decoded.next_id) ~= "number"
    then
      error("Invalid Handoff state; restore or move aside " .. filename(root))
    end
    for _, note in ipairs(decoded.notes) do
      if
        type(note.id) ~= "number"
        or type(note.reference) ~= "string"
        or type(note.note) ~= "string"
        or type(note.path) ~= "string"
        or type(note.start_line) ~= "number"
        or type(note.end_line) ~= "number"
        or type(note.code) ~= "table"
      then
        error("Invalid Review Note in " .. filename(root))
      end
    end
    data = decoded
  end
  cache[root] = { data = data, raw = raw }
  return data
end

M.save = function(root)
  if not options.persistence then
    return
  end
  local entry = cache[root]
  local path = filename(root)
  if read(path) ~= entry.raw then
    error("Handoff state changed in another Neovim instance; restart before saving (disk state was preserved)")
  end
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p", 448)
  local raw = vim.json.encode(entry.data)
  local temp = path .. "." .. vim.fn.getpid() .. ".tmp"
  local ok = vim.fn.writefile({ raw }, temp) == 0
  if ok then
    vim.fn.setfperm(temp, "rw-------")
    ok = (vim.uv or vim.loop).fs_rename(temp, path) ~= nil
  end
  if not ok then
    vim.fn.delete(temp)
    error("Could not save Handoff state to " .. path)
  end
  entry.raw = raw
end

return M
