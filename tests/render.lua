-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/render.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local api = vim.api
local render = require("komado.render")
local buf = api.nvim_create_buf(false, true)
vim.bo[buf].modifiable = false

local function draw(lines, marks)
  local extmarks = {}
  for _, m in ipairs(marks) do
    extmarks[#extmarks + 1] = { row = m[1], col = m[2], end_col = m[3], hl = m[4] }
  end
  render.flush(buf, lines, extmarks)
  local actual, ids = {}, {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })) do
    actual[#actual + 1] = { mark[2], mark[3], mark[4].end_col, mark[4].hl_group }
    ids[#ids + 1] = mark[1]
  end
  assert(vim.deep_equal(actual, marks), "incorrect highlights: " .. vim.inspect(actual))
  local text = api.nvim_buf_get_lines(buf, 0, -1, false)
  assert(vim.deep_equal(text, #lines == 0 and { "" } or lines), "incorrect panel text: " .. vim.inspect(text))
  assert(not vim.bo[buf].modifiable, "restore the original buffer options")
  return ids, api.nvim_buf_get_changedtick(buf)
end

local _, empty_tick = draw({}, {})
draw({}, {})
assert(api.nvim_buf_get_changedtick(buf) == empty_tick, "an empty panel must stay unchanged")

local lines = { "title", "日本語", "other", "last" }
local marks = {
  { 0, 0, 5, "Title" },
  { 1, 0, 3, "ErrorMsg" },
  { 1, 3, 9, "Title" },
  { 3, 0, 4, "Comment" },
}
local first, tick = draw(lines, marks)
assert(vim.deep_equal(first, draw(lines, marks)), "identical redraw reuses every extmark")
local recolored = {
  marks[1],
  { 1, 0, 3, "ErrorMsg" },
  { 1, 3, 9, "Comment" },
  { 2, 0, 5, "Title" },
  marks[4],
}
local ids, next_tick = draw(lines, recolored)
assert(next_tick == tick, "changing highlights leaves text alone")
assert(ids[1] == first[1] and ids[5] == first[4], "untouched rows preserve their extmarks")

local inserted = draw({ "title", "new", "日本語", "other", "last" }, {
  marks[1],
  { 1, 0, 3, "Comment" },
  { 2, 0, 3, "ErrorMsg" },
  { 2, 3, 9, "Comment" },
  { 4, 0, 4, "Title" },
})
assert(inserted[3] == ids[2] and inserted[4] == ids[3], "insertion moves the untouched suffix")
local removed = draw({ "title", "last" }, { marks[1], { 1, 0, 4, "Title" } })
assert(removed[2] == inserted[5], "deletion moves the untouched suffix")

-- An external edit can invalidate a snapshot without changing the line count.
vim.bo[buf].modifiable = true
api.nvim_buf_set_lines(buf, 0, 1, false, { "unexpected" })
vim.bo[buf].modifiable = false
draw({ "title", "last" }, { marks[1], { 1, 0, 4, "Title" } })
local ok = pcall(render.flush, buf, { "bad\nline" }, {})
assert(not ok and not vim.bo[buf].modifiable, "failed writes restore modifiable")
draw({ "title", "last" }, { marks[1], { 1, 0, 4, "Title" } })
draw({}, {})
api.nvim_buf_delete(buf, { force = true })
print("PASS: incremental highlights, empty panels and full resynchronization")
