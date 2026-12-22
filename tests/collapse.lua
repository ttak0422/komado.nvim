-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/collapse.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 160
vim.o.lines = 45
local api = vim.api
local komado = require("komado")
local dsl = require("komado.dsl")
local Column, Row = dsl.Column, dsl.Row
local vertical = require("komado.utils").vertical
local editor = api.nvim_get_current_win()

local values = { Count = "2", Sessions = "Running" }
local updates = { Count = 0, Sessions = 0 }
local function entry(name)
  return {
    update = {
      "User",
      pattern = name,
      callback = function()
        updates[name] = updates[name] + 1
      end,
    },
    provider = function()
      return assert(values[name], "missing " .. name)
    end,
  }
end

local function update(name, value)
  values[name] = value
  api.nvim_exec_autocmds("User", { pattern = name, modeline = false })
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1000, function()
      return done
    end),
    "scheduled update timed out"
  )
end

komado.setup({
  panels = {
    left = { window = { size = 16 }, root = Row({ provider = "Files" }) },
    top = {
      window = { size = 5, sticky = true },
      root = Column({ { provider = "Buffers" }, { provider = "init.lua" } }),
      collapsed = { root = Row({ { provider = "Buffers" }, { provider = " Changes" } }) },
    },
    right = {
      initial = "collapsed",
      window = { size = 24, padding = 1, sticky = true },
      commands = {
        switch = function(state)
          komado.toggle_collapse(state.id)
        end,
        switch_visual = function() end,
      },
      mappings = { q = "switch" },
      root = Column({ entry("Sessions"), { provider = "Review" }, { provider = "Tests" } }),
      collapsed = {
        root = Column({ entry("Count"), vertical("Agent", { mappings = { x = "switch" } }) }),
        mappings = { e = "switch", u = "switch" },
      },
    },
  },
})
local panels = komado.open()
local top, right = panels.top, panels.right
local win, buf = right.winid, right.bufnr
local function check_right(collapsed, first)
  assert(right.collapsed == collapsed and komado.get_state("right") == right, "track the visible mode")
  assert(right.winid == win and right.bufnr == buf, "switch views in place")
  assert(api.nvim_win_get_width(win) == (collapsed and 1 or 24), "apply the active width")
  assert(api.nvim_buf_get_lines(buf, 0, 1, false)[1] == first, "apply the active root and padding")
end

local function mapped(mode, lhs)
  return vim.iter(api.nvim_buf_get_keymap(buf, mode)):any(function(mapping)
    return mapping.lhs == lhs
  end)
end

check_right(true, "2")
assert(
  vim.deep_equal(api.nvim_buf_get_lines(buf, 1, -1, false), { "A", "g", "e", "n", "t" }),
  "place each letter on its own row"
)
assert(api.nvim_get_current_win() == editor and not top.collapsed, "open uses each initial view without focus")
update("Count", "3")
check_right(true, "3")
komado.open({ position = "right", focus = true })
vim.keymap.set("n", "u", function() end, { buffer = buf })
api.nvim_win_set_cursor(win, { 5, 0 })
api.nvim_feedkeys("x", "mx", false)
check_right(false, " Running")
assert(api.nvim_get_current_win() == win, "expanding from an item keeps focus")
assert(not mapped("n", "x") and not mapped("n", "e") and mapped("x", "q"), "replace row and panel mappings")
assert(mapped("n", "u") and not mapped("x", "u"), "honor a user's replacement of a retired mapping")
update("Sessions", "Waiting")
check_right(false, " Waiting")
api.nvim_win_set_cursor(win, { 3, 2 })
api.nvim_set_current_win(win)
api.nvim_feedkeys("q", "mx", false)
check_right(true, "3")
assert(not mapped("n", "q") and not mapped("x", "q"), "remove normal and visual mappings together")
assert(api.nvim_win_get_cursor(win)[1] == 5, "restore collapsed cursor")
update("Sessions", "Done")
check_right(true, "3")
assert(updates.Sessions == 1 and updates.Count == 1, "only the active view listens for updates")
api.nvim_set_current_win(win)
api.nvim_feedkeys("e", "mx", false)
check_right(false, " Done")
assert(vim.deep_equal(api.nvim_win_get_cursor(win), { 3, 2 }), "restore expanded cursor")

api.nvim_set_current_win(editor)
komado.collapse({ position = "top" })
komado.open()
assert(api.nvim_win_get_height(top.winid) == 1 and api.nvim_get_current_win() == editor, "keep the visible view")
check_right(false, " Done")
komado.toggle_collapse()
assert(not top.collapsed and not right.collapsed, "the first toggle of a mixed layout expands all panels")
-- The top has already switched by the time the right provider fails.
values.Count = nil
local ok, err = pcall(komado.collapse, { focus = true })
assert(not ok and err:find("missing Count"), "report the failing provider")
assert(api.nvim_get_current_win() == editor and komado.get_state("left"), "keep focus and the ordinary sidebar")
assert(not top.collapsed and api.nvim_win_get_height(top.winid) == 5, "restore the top panel")
assert(api.nvim_buf_get_lines(top.bufnr, 1, 2, false)[1] == "init.lua", "restore the original content")
check_right(false, " Done")
values.Count = "3"
komado.toggle_collapse()
assert(not komado.get_state("left"), "panels without a collapsed view close")
check_right(true, "3")
vim.cmd.tabnew()
api.nvim_exec_autocmds("VimResized", { modeline = false })
assert(api.nvim_win_get_height(top.winid) == 1 and api.nvim_win_get_width(right.winid) == 1, "refit collapsed views")
assert(not komado.get_state("left"), "hidden panels stay hidden across tabs")
vim.cmd.tabclose()
komado.toggle_collapse()
assert(komado.get_state("left") and api.nvim_win_get_height(top.winid) == 5, "expand the whole layout")
assert(api.nvim_win_get_width(right.winid) == 24 and right.bufnr == buf, "restore the sidebar across tabs")
komado.close("right")
assert(not komado.get_state("right") and komado.open("right").collapsed, "reopen in the configured initial mode")
komado.close()

-- Single-panel setups retain show/hide behavior and can opt into a custom height.
komado.setup({ window = { position = "bottom", size = 6 } })
komado.toggle_collapse()
assert(komado.get_state() and not komado.get_state().collapsed, "toggle from hidden expands")
komado.toggle_collapse()
assert(not komado.get_state(), "toggle without a collapsed view hides")
komado.setup({ window = { position = "bottom", size = 6 }, collapsed = { window = { size = 2 } } })
komado.collapse("bottom")
local bottom = komado.get_state()
assert(api.nvim_win_get_height(bottom.winid) == 2, "custom collapsed height")
local closed = {}
api.nvim_create_autocmd("User", {
  pattern = { "KomadoWindowBeforeClose", "KomadoWindowAfterClose" },
  callback = function(args)
    closed[#closed + 1] = args.data.collapsed
  end,
})
komado.expand(bottom.id, { focus = true })
assert(api.nvim_win_get_height(bottom.winid) == 6 and api.nvim_get_current_win() == bottom.winid, "focus on expand")
for _, bad in ipairs({
  { initial = "unknown" },
  { initial = "collapsed" },
  { collapsed = true },
  { collapsed = { commands = {} } },
  { collapsed = { root = "bad" } },
  { collapsed = { window = { size = 0 } } },
  { collapsed = { window = { sticky = false } } },
  { panels = { right = { collapsed = { window = { size = { rows = 1 } } } } } },
}) do
  assert(not pcall(komado.setup, bad), "reject invalid view configuration")
  assert(komado.get_state() == bottom and api.nvim_win_is_valid(bottom.winid), "keep the current panel on error")
end
komado.collapse()
assert(#closed == 0, "switching views does not emit window close events")
komado.close()
assert(vim.deep_equal(closed, { true, true }), "both close events report the outgoing view")
print("PASS: independent collapsed views, keymaps, updates, cursors and show/hide fallback")
