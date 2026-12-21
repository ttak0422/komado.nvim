-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/panel_routing.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 180
vim.o.lines = 50
vim.o.swapfile = false
local api = vim.api
local komado = require("komado")
local Line = require("komado.dsl").Line
local edges = { "left", "top", "right", "bottom" }

local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "scheduled panel updates timed out"
  )
end

local function panel(edge)
  local root = {
    Line({
      provider = function()
        return "editor " .. api.nvim_get_current_win()
      end,
    }),
  }
  for n = 2, 10 do
    root[n] = Line({ provider = edge .. " " .. n })
  end
  return { window = { size = 8 }, root = root }
end

local function check_panels(editor)
  for _, edge in ipairs(edges) do
    local state = komado.get_state(edge)
    assert(api.nvim_win_get_buf(state.winid) == state.bufnr, edge .. " keeps its own buffer")
    if editor then
      local title = api.nvim_buf_get_lines(state.bufnr, 0, 1, false)[1]
      assert(title == "editor " .. editor, edge .. " provider used " .. title)
    end
  end
end

local panels = {}
for _, edge in ipairs(edges) do
  panels[edge] = panel(edge)
end
komado.setup({ panels = panels })
local tab = api.nvim_get_current_tabpage()
local other = api.nvim_get_current_win()
vim.cmd("rightbelow vnew")
local editor = api.nvim_get_current_win()
komado.open()

-- Passing through other panels must not change the editor for providers or file opens.
api.nvim_set_current_win(komado.get_state("left").winid)
api.nvim_set_current_win(komado.get_state("bottom").winid)
komado.redraw()
check_panels(editor)
local file = api.nvim_create_buf(true, false)
api.nvim_buf_set_lines(file, 0, -1, false, { "first", "second" })
api.nvim_set_current_buf(file)
api.nvim_win_set_cursor(0, { 2, 1 })
settle()
check_panels()
assert(api.nvim_get_current_win() == editor and api.nvim_get_current_buf() == file, "use the last editor")
assert(vim.deep_equal(api.nvim_win_get_cursor(editor), { 2, 1 }), "transfer the opener's cursor")

-- All panels reuse their buffers, each remembering a separate cursor in each tab.
local buffers = {}
for i, edge in ipairs(edges) do
  local state = komado.get_state(edge)
  buffers[edge] = state.bufnr
  api.nvim_win_set_cursor(state.winid, { i + 1, 1 })
end
vim.cmd("tabnew")
settle()
assert(#api.nvim_tabpage_list_wins(tab) == 2, "detach every panel from the original tab")
check_panels(api.nvim_get_current_win())
for i, edge in ipairs(edges) do
  local state = komado.get_state(edge)
  assert(state.bufnr == buffers[edge], edge .. " reuses its buffer")
  api.nvim_win_set_cursor(state.winid, { i + 5, 2 })
end
api.nvim_set_current_tabpage(tab)
settle()
check_panels(editor)
for i, edge in ipairs(edges) do
  local state = komado.get_state(edge)
  assert(vim.deep_equal(api.nvim_win_get_cursor(state.winid), { i + 1, 1 }), edge .. " restores its own cursor")
end

-- Two replacements before either scheduled restore runs must both survive.
-- All editors and incoming buffers have unsaved changes, so each needs a safe split.
local original = api.nvim_win_get_buf(other)
api.nvim_buf_set_lines(original, 0, -1, false, { "unsaved" })
local focused = komado.get_state("right").winid
api.nvim_set_current_win(focused)
local incoming = {}
for _, edge in ipairs({ "top", "left" }) do
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(buf, 0, -1, false, { edge })
  incoming[edge] = buf
  api.nvim_win_set_buf(komado.get_state(edge).winid, buf)
end
settle()
check_panels()
assert(api.nvim_get_current_win() == focused, "background opens keep panel focus")
assert(api.nvim_win_get_buf(other) == original and api.nvim_win_get_buf(editor) == file, "protect both editors")
for edge, buf in pairs(incoming) do
  assert(vim.fn.bufwinid(buf) ~= -1 and vim.bo[buf].modified, edge .. " keeps the incoming edit visible")
end

komado.close()
print("PASS: multi-panel editor context, tab cursors and file routing")
