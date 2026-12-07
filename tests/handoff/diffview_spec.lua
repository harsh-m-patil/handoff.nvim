local handoff = require("handoff")

describe("Diffview integration", function()
  local saved, buffers
  before_each(function()
    saved = {}
    buffers = {}
    for _, name in ipairs({ "diffview", "diffview.lib", "diffview.vcs.rev" }) do
      saved[name] = package.loaded[name]
    end
  end)

  after_each(function()
    handoff.clear_review_notes()
    for _, buf in ipairs(buffers) do
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    for _, name in ipairs({ "diffview", "diffview.lib", "diffview.vcs.rev" }) do
      package.loaded[name] = saved[name]
    end
  end)

  local function pane(name, revision, path)
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    vim.api.nvim_buf_set_name(buf, name)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "old line", "deleted line" })
    vim.api.nvim_set_current_buf(buf)
    package.loaded["diffview.vcs.rev"] = { RevType = { COMMIT = 1, STAGE = 2 } }
    package.loaded["diffview.lib"] = {
      views = {
        {
          cur_entry = {
            layout = {
              files = function()
                return { { bufnr = buf, path = path or "src/old name.lua", rev = revision } }
              end,
            },
          },
        },
      },
    }
    return buf
  end

  it("opens all uncommitted changes against HEAD, or a branch merge base", function()
    local calls = {}
    package.loaded.diffview = {
      open = function(args)
        table.insert(calls, args)
      end,
    }
    vim.cmd.runtime({ "plugin/handoff.lua", bang = true })
    vim.cmd.HandoffReview()
    vim.cmd("HandoffReview origin/main")
    handoff.review("HEAD~2..HEAD")
    assert.are.same({ { "HEAD" }, { "origin/main...HEAD" }, { "HEAD~2..HEAD" } }, calls)
    assert.has_error(function()
      handoff.review("--cached")
    end, "Review base must be a Git revision or revision range")
  end)

  it("exports historical paths and revisions rather than virtual URIs", function()
    local buf = pane("diffview:///worktree/git-dir/abc/src/old name.lua", { type = 1, commit = "abc123" })
    handoff.add_review_note("Keep this deleted line", 2, 2)
    assert.are.equal("src/old name.lua@abc123:2 Keep this deleted line", handoff.export_review_notes())
    local ns = vim.api.nvim_get_namespaces().handoff_review_notes
    assert.are.equal(1, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))

    package.loaded["diffview.lib"].views[1].cur_entry.layout.files = function()
      return { { bufnr = buf, path = "src/old name.lua", rev = { type = 1, commit = "def456" } } }
    end
    handoff.refresh_review_note_ghost_text(buf)
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  end)

  it("distinguishes index lines from working-tree lines", function()
    pane("diffview:///repo/.git/:0:/file.lua", { type = 2, stage = 0 }, "file.lua")
    assert.are.equal("file.lua@index-stage-0:1:2", handoff.copy_reference(1, 2))
  end)

  it("rejects empty panes without adding notes or overwriting the clipboard", function()
    pane("diffview://null", { type = 1, commit = "abc123" })
    vim.fn.setreg("+", "keep")
    assert.is_false(pcall(handoff.copy_reference))
    assert.is_false(pcall(handoff.add_review_note, "Invalid"))
    assert.are.equal("keep", vim.fn.getreg("+"))
    assert.are.same({}, handoff._list_review_notes())
  end)
end)
