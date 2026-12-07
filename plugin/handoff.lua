vim.api.nvim_create_user_command("HandoffReview", function(opts)
  require("handoff").review(opts.args ~= "" and opts.args or nil)
end, { nargs = "?", desc = "Review working tree or branch changes in Diffview" })

vim.api.nvim_create_user_command("HandoffCopyReference", function(opts)
  require("handoff").copy_reference(opts.line1, opts.line2)
end, { range = true })

vim.api.nvim_create_user_command("HandoffAddReviewNote", function(opts)
  if opts.args ~= "" then
    require("handoff").add_review_note(opts.args, opts.line1, opts.line2)
    return
  end

  require("handoff").prompt_review_note(opts.line1, opts.line2)
end, { range = true, nargs = "?" })

vim.api.nvim_create_user_command("HandoffInspectReviewNotes", function()
  require("handoff").inspect_review_notes()
end, {})

vim.api.nvim_create_user_command("HandoffExportReviewNotes", function()
  require("handoff").export_review_notes()
end, {})

vim.api.nvim_create_user_command("HandoffClearReviewNotes", function()
  require("handoff").clear_review_notes()
end, {})

for command, method in pairs({
  HandoffReviewNotes = "open_review_notes",
  HandoffEditReviewNote = "edit_review_note",
  HandoffExportAgentReview = "export_agent_review",
  HandoffCheckpoint = "checkpoint",
  HandoffReviewIteration = "review_iteration",
}) do
  vim.api.nvim_create_user_command(command, function()
    require("handoff")[method]()
  end, {})
end

local group = vim.api.nvim_create_augroup("HandoffReviewNoteGhostText", { clear = true })
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
  group = group,
  callback = function(args)
    require("handoff").refresh_review_note_ghost_text(args.buf)
  end,
})
