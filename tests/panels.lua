-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/panels.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 180
vim.o.lines = 50
local api = vim.api
local komado = require("komado")
local Line = require("komado.dsl").Line
local edges = { "left", "top", "right", "bottom" }
local editor = api.nvim_get_current_win()
local editor_buf = api.nvim_get_current_buf()

local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "scheduled updates timed out"
  )
end

local rendered, opened, closed = {}, {}, {}
for pattern, log in pairs({
  KomadoRenderPost = rendered,
  KomadoWindowAfterOpen = opened,
  KomadoWindowAfterClose = closed,
}) do
  api.nvim_create_autocmd("User", {
    pattern = pattern,
    callback = function(args)
      local edge = args.data.position
      log[edge] = (log[edge] or 0) + 1
    end,
  })
end

local function update(edge)
  api.nvim_exec_autocmds("User", { pattern = "Refresh_" .. edge, modeline = false })
end

local calls = {}
local shared = Line({
  static = { data = { count = 0 } },
  provider = function(self)
    self.data.count = self.data.count + 1
    return "count " .. self.data.count
  end,
})

local function spec(edge, color)
  local count = 0
  return {
    window = { size = 8 },
    commands = {
      select = function(st, ctx)
        calls[#calls + 1] = { edge, st.id, ctx.self_ref.label }
      end,
    },
    mappings = { x = "select" },
    root = {
      Line({
        static = { label = edge },
        mappings = { ["<CR>"] = "select" },
        hl = { fg = color },
        update = { "User", pattern = "Refresh_" .. edge },
        provider = function()
          count = count + 1
          return edge .. count
        end,
      }),
      shared,
      require("komado.utils").separator("-"),
    },
  }
end

local panels = {}
for i, edge in ipairs(edges) do
  panels[edge] = spec(edge, 0xff0000 + i)
end
komado.setup({ panels = panels })
assert(not next(komado.get_state()), "setup is lazy")
local states = komado.open()
assert(api.nvim_get_current_win() == editor and #api.nvim_list_wins() == 5, "open all without taking focus")
local function line(st, n)
  return api.nvim_buf_get_lines(st.bufnr, n - 1, n, false)[1]
end
for i, edge in ipairs(edges) do
  local st = states[edge]
  assert(komado.get_state(edge) == st and st.id == edge and opened[edge] == 1, "one state and open event per edge")
  assert(api.nvim_buf_get_name(st.bufnr) == "komado://" .. edge, "unique panel buffer name")
  assert(line(st, 1) == edge .. 1 and line(st, 2) == "count 1", "independent providers and shared spec state")
  assert(#line(st, 3) == api.nvim_win_get_width(st.winid), "first render uses the final layout")
  local mark = api.nvim_buf_get_extmarks(st.bufnr, -1, 0, -1, { details = true })[1]
  assert(api.nvim_get_hl(0, { name = mark[4].hl_group }).fg == 0xff0000 + i, "independent inline highlights")
  api.nvim_set_current_win(st.winid)
  for _, key in ipairs({ "x", "<CR>" }) do
    api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), "mx", false)
    assert(vim.deep_equal(table.remove(calls), { edge, edge, edge }), "dispatch the owning command and context")
  end
end

settle()
local before = vim.deepcopy(rendered)
update("left")
update("left")
update("bottom")
settle()
assert(line(states.left, 1) == "left2" and line(states.bottom, 1) == "bottom2", "refresh the two invalidated providers")
assert(rendered.left == before.left + 1 and rendered.bottom == before.bottom + 1, "batch each panel independently")
assert(rendered.top == before.top and rendered.right == before.right, "events only redraw their owner")
komado.redraw("top")
assert(rendered.top == before.top + 1 and rendered.right == before.right, "redraw a single panel")
assert(line(states.top, 1) == "top1", "explicit redraw reuses the component cache")

komado.open("right", { focus = true })
assert(api.nvim_get_current_win() == states.right.winid and opened.right == 1, "focus a panel that is already open")
api.nvim_win_set_buf(states.left.winid, states.right.bufnr)
settle()
assert(
  api.nvim_win_get_buf(states.left.winid) == states.left.bufnr and api.nvim_win_get_buf(editor) == editor_buf,
  "never transfer a panel buffer to the editor"
)
komado.close("right", { keep_buffer = true })
assert(api.nvim_get_current_win() == editor, "closing a focused panel returns to editing")
assert(not states.right.winid and api.nvim_buf_is_valid(states.right.bufnr), "keep the requested buffer")
assert(komado.open({ position = "right" }) == states.right, "reuse the kept state")
local old = states.bottom.bufnr
komado.toggle("bottom")
assert(not komado.get_state("bottom") and not api.nvim_buf_is_valid(old), "toggle off deletes one buffer")
assert(komado.get_state("left") == states.left and closed.bottom == 1 and not closed.left, "other panels stay open")
vim.cmd.tabnew()
assert(#api.nvim_tabpage_list_wins(0) == 4 and not komado.get_state("bottom"), "only active panels follow the tab")
vim.cmd.tabclose()
settle()
assert(
  #api.nvim_tabpage_list_wins(0) == 4 and states.right.winid and opened.right == 2,
  "silent reattach after tabclose"
)
komado.toggle()
assert(#api.nvim_list_wins() == 5 and komado.get_state("bottom").bufnr ~= old, "toggle completes a partial layout")
komado.toggle()
assert(#api.nvim_list_wins() == 1 and not next(komado.get_state()), "toggle hides a complete layout")

-- An E36 partway through a batch must not leave blank windows or buffers.
local existing = komado.open("left")
local buffers = api.nvim_list_bufs()
vim.o.winheight = 20
vim.o.winminheight = 20
local ok, err = pcall(komado.open)
vim.o.winminheight = 1
vim.o.winheight = 1
assert(not ok and err:find("E36"), "the requested layout does not fit")
assert(komado.get_state("left") == existing and #api.nvim_list_wins() == 2, "keep the original open panel")
assert(not komado.get_state("top") and vim.deep_equal(buffers, api.nvim_list_bufs()), "discard partial allocations")
states = komado.open()
for _, bad in ipairs({
  { panels = {} },
  { panels = { center = {} } },
  { panels = { left = {}, right = { window = { position = "left" } } } },
  { panels = { left = {} }, root = {} },
  { panels = { bottom = { window = { size = { columns = 5 } } } } },
  { panels = { top = { window = { size = { rows = 3, ratio = 0.5 } } } } },
}) do
  assert(not pcall(komado.setup, bad), "reject invalid panel configuration")
  assert(
    komado.get_state("right") == states.right and api.nvim_win_is_valid(states.right.winid),
    "failed setup preserves the active layout"
  )
end
assert(not pcall(komado.open, "center"), "an unknown edge must not open all panels")

-- Switching from a tab containing only panels must not strand duplicate windows.
api.nvim_win_close(editor, true)
vim.cmd.tabnew()
vim.cmd.tabprevious()
assert(#api.nvim_tabpage_list_wins(0) == 5, "reattach with no duplicate panels")
komado.close()
assert(#api.nvim_tabpage_list_wins(0) == 1 and vim.bo.buftype == "", "leave an ordinary editor in the tab")
vim.cmd.tabonly()

komado.open()
update("left")
komado.setup({ window = { position = "right", size = 24.5, padding = 0.5 }, root = { Line({ provider = "legacy" }) } })
local legacy = komado.open({ focus = true })
assert(api.nvim_win_get_width(legacy.winid) == 24, "preserve rounding for computed sidebar sizes")
settle()
assert(
  komado.get_state() == legacy and api.nvim_buf_get_name(legacy.bufnr) == "komado://sidebar",
  "preserve the single panel API"
)
assert(api.nvim_get_current_win() == legacy.winid and line(legacy, 1) == "legacy", "support legacy focus and root")
local renders = rendered.left
update("left")
settle()
assert(rendered.left == renders and #api.nvim_list_wins() == 2, "setup discards old callbacks and panels")
komado.close()
print("PASS: independent panel commands, rendering, lifecycle and compatibility")
