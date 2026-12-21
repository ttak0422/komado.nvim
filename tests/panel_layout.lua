-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/panel_layout.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 180
vim.o.lines = 50
local api = vim.api
local komado = require("komado")
local window = require("komado.window")

local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "scheduled layout update timed out"
  )
end

komado.setup({
  panels = {
    top = { window = { size = { rows = 4 }, sticky = true } },
    bottom = { window = { size = { ratio = 0.2, min = 7, max = 12 }, sticky = true } },
    left = { window = { size = 24, sticky = true } },
    right = { window = { size = { ratio = 0.2, min = 21, max = 42 }, sticky = true } },
  },
})
local editor = api.nvim_get_current_win()
-- Open in a deliberately interleaved order. Repositioning one panel must
-- not equalize another or leave the sticky edges fighting over the corners.
local top = komado.open("top")
local left = komado.open("left")
local bottom = komado.open("bottom")
local right = komado.open("right")
local states = { top, bottom, left, right }
local function check_edges(left_width, right_width, top_height, bottom_height)
  settle()
  local kind, columns = unpack(vim.fn.winlayout())
  assert(
    kind == "row" and #columns == 3 and columns[1][2] == left.winid and columns[3][2] == right.winid,
    "sidebars span full height"
  )
  local middle, rows = unpack(columns[2])
  assert(
    middle == "col" and rows[1][2] == top.winid and rows[#rows][2] == bottom.winid,
    "horizontal panels span the middle"
  )
  assert(
    api.nvim_win_get_width(left.winid) == left_width and api.nvim_win_get_width(right.winid) == right_width,
    "sidebar widths"
  )
  assert(
    api.nvim_win_get_height(top.winid) == top_height and api.nvim_win_get_height(bottom.winid) == bottom_height,
    "horizontal panel heights"
  )
  assert(not window.ensure_positions(states), "an already settled layout must not move again")
end
check_edges(24, 36, 4, 10)
assert(api.nvim_get_current_win() == editor, "opening all four panels keeps editor focus")
for _, st in ipairs(states) do
  local wo = vim.wo[st.winid]
  local horizontal = st == top or st == bottom
  assert(wo.winfixheight == horizontal and wo.winfixwidth ~= horizontal, "fix just the panel's configured axis")
end

api.nvim_win_set_height(bottom.winid, 8)
api.nvim_win_set_width(left.winid, 26)
api.nvim_exec_autocmds("WinResized", { modeline = false })
check_edges(26, 36, 4, 8)
vim.cmd("wincmd =")
check_edges(26, 36, 4, 8)

for _, command in ipairs({ "botright copen 4", "topleft 15vnew" }) do
  vim.cmd(command)
  local extra = api.nvim_get_current_win()
  check_edges(26, 36, 4, 8)
  assert(api.nvim_get_current_win() == extra, "sticky repairs preserve focus")
  api.nvim_win_close(extra, true)
  check_edges(26, 36, 4, 8)
end

vim.o.columns = 220
vim.o.lines = 70
api.nvim_exec_autocmds("VimResized", { modeline = false })
check_edges(24, 42, 4, 12)
komado.close()

-- A file opened in the last remaining panel needs a new editor on its inner edge.
for _, position in ipairs({ "top", "bottom" }) do
  komado.setup({ window = { position = position, size = 6 } })
  local prior = api.nvim_get_current_win()
  local panel = komado.open({ focus = true })
  api.nvim_win_close(prior, true)
  local file = api.nvim_create_buf(true, false)
  api.nvim_set_current_buf(file)
  settle()
  local kind, rows = unpack(vim.fn.winlayout())
  assert(kind == "col" and rows[position == "top" and 1 or 2][2] == panel.winid, "split toward the editor")
  assert(
    api.nvim_win_get_height(panel.winid) == 6 and api.nvim_win_get_buf(panel.winid) == panel.bufnr,
    "restore panel size and buffer"
  )
  assert(api.nvim_get_current_buf() == file and not vim.wo.winfixheight, "focus the new ordinary editing window")
  komado.close()
end
print("PASS: four-edge layout, sticky repairs, resize and horizontal file fallback")
