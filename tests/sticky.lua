-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/sticky.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.equalalways = false
local api = vim.api
local komado = require("komado")

local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "scheduled window updates timed out"
  )
end

local function fixture(side, sticky)
  komado.close()
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  komado.setup({ window = { position = side, sticky = sticky, size = 16 } })
  local state = komado.open()
  api.nvim_win_set_width(state.winid, 19)
  settle()
  return state
end

local function check_edge(state)
  local kind, children = unpack(vim.fn.winlayout())
  local index = state.spec.window.position == "left" and 1 or #children
  assert(kind == "row" and children[index][2] == state.winid, vim.inspect(vim.fn.winlayout()))
  assert(api.nvim_win_get_buf(state.winid) == state.bufnr, "keep the sidebar buffer")
  assert(api.nvim_win_get_width(state.winid) == 19, "keep the manually resized width")
end

local function test_panels(side)
  local state = fixture(side, true)
  local first = api.nvim_get_current_win()
  local height = api.nvim_win_get_height(state.winid)
  local width = api.nvim_win_get_width(first)
  vim.cmd("rightbelow 21vnew")
  local second = api.nvim_get_current_win()
  vim.cmd("rightbelow split")
  local editor = api.nvim_get_current_win()
  settle()
  local original = vim.fn.winlayout()
  local function check_widths()
    assert(api.nvim_win_get_width(first) == width - 22, "keep the first column width")
    assert(
      api.nvim_win_get_width(second) == 21 and api.nvim_win_get_width(editor) == 21,
      "keep the nested editor widths"
    )
  end

  for _, command in ipairs({ "botright copen 4", "topleft 4new", "botright 4split" }) do
    vim.cmd(command)
    local panel = api.nvim_get_current_win()
    local previous = vim.fn.win_getid(vim.fn.winnr("#"))
    settle()
    check_edge(state)
    check_widths()
    assert(api.nvim_win_get_height(state.winid) == height, "use the full height")
    assert(
      api.nvim_win_get_width(panel) == width and api.nvim_win_get_height(panel) == 4,
      "fit the panel beside the sidebar"
    )
    assert(
      api.nvim_get_current_win() == panel and vim.fn.win_getid(vim.fn.winnr("#")) == previous,
      "preserve current and previous windows"
    )
    api.nvim_win_close(panel, true)
    api.nvim_set_current_win(editor)
    settle()
    assert(vim.deep_equal(original, vim.fn.winlayout()), "closing the panel must restore the original layout")
    check_widths()
  end

  local float = api.nvim_open_win(0, false, { relative = "editor", row = 0, col = 0, width = 10, height = 2 })
  settle()
  assert(
    vim.deep_equal(original, vim.fn.winlayout()) and api.nvim_win_get_config(float).relative == "editor",
    "leave floating windows alone"
  )
  api.nvim_win_close(float, true)

  -- Simulate a plugin opening the list without nested window events.
  api.nvim_create_autocmd("QuickFixCmdPost", {
    pattern = "cgetexpr",
    once = true,
    callback = function()
      vim.cmd("botright copen 4")
      api.nvim_set_current_win(editor)
    end,
  })
  vim.cmd([[cgetexpr 'example.txt:1:1:entry']])
  settle()
  assert(vim.fn.getqflist({ winid = 0 }).winid ~= 0, "the autocommand must open quickfix")
  check_edge(state)
  check_widths()
  assert(api.nvim_get_current_win() == editor, "background opens must keep editor focus")
  vim.cmd("cclose")

  -- Move an existing split after WinNew has already been processed.
  settle()
  vim.cmd("wincmd J")
  api.nvim_exec_autocmds("WinResized", { modeline = false })
  settle()
  check_edge(state)
  assert(api.nvim_get_current_win() == editor, "keep focus on the moved split")
end

assert(
  not pcall(require("komado.config").normalize, { window = { sticky = "true" } }),
  "reject non-boolean sticky options"
)
for _, side in ipairs({ "left", "right" }) do
  test_panels(side)
end

local state = fixture("left", true)
vim.cmd("botright 4new")
komado.close({ keep_buffer = true })
settle()
assert(not state.winid and #api.nvim_tabpage_list_wins(0) == 2, "a queued repair must not reopen Komado")

fixture("left", true)
vim.cmd("botright 4new")
vim.cmd("tabnew")
local new_layout = vim.fn.winlayout()
settle()
assert(vim.deep_equal(new_layout, vim.fn.winlayout()), "a queued repair must stay in its tab")

fixture("left")
vim.cmd("botright copen 4")
settle()
assert(vim.fn.winlayout()[1] == "col", "sticky is off by default, including after repeated setup")
komado.close()
print("PASS: sticky sidebar layout and lifecycle")
