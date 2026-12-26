-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/updates.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns = 180
local api = vim.api
local komado = require("komado")
local Line = require("komado.dsl").Line
local mapped_list = require("komado.utils").mapped_list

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

local function fire(pattern)
  api.nvim_exec_autocmds("User", { pattern = pattern, modeline = false })
end

local function listeners(pattern)
  return #api.nvim_get_autocmds({ event = "User", pattern = pattern })
end

local items = { "one", "two", "three" }
local calls = {}
local renders = 0
local rows = mapped_list(function()
  renders = renders + 1
  return items
end, function(item)
  assert(item ~= "error", "row factory failed")
  return Line({
    {
      provider = item,
      update = {
        "User",
        pattern = "KomadoTestRow",
        callback = function()
          calls[#calls + 1] = item
        end,
      },
    },
  })
end)
local function heading()
  return Line({ provider = "heading", update = { "User", pattern = "KomadoTestHeading" } })
end
komado.setup({
  panels = {
    left = { root = { heading(), rows } },
    right = { root = { heading() } },
  },
})
local left = komado.open().left
for _ = 1, 20 do
  komado.redraw("left")
end
assert(listeners("KomadoTestHeading") == 2, "preserve listeners outside the rebuilt list")
assert(listeners("KomadoTestRow") == 3, "only the current rows own listeners")
items = { "replacement", "error" }
assert(not pcall(komado.redraw, "left"), "a broken row factory must report the error")
assert(listeners("KomadoTestRow") == 3, "the previous rows are still live until replacement succeeds")
items = { "replacement" }
komado.redraw("left")
fire("KomadoTestRow")
settle()
assert(vim.deep_equal(calls, items), "discard callbacks of replaced and removed descendants")
items = {}
komado.redraw("left")
assert(listeners("KomadoTestRow") == 0, "an empty list releases every row")

items = { "old" }
komado.redraw("left")
fire("KomadoTestRow")
komado.close("left", { keep_buffer = true })
local count = renders
fire("KomadoTestRow")
komado.redraw()
settle()
assert(renders == count and #calls == 2, "a hidden panel does no work, including queued redraws")
assert(listeners("KomadoTestRow") == 0 and listeners("KomadoTestHeading") == 1, "only the other panel stays active")
items = { "new" }
assert(komado.open("left") == left, "keep_buffer reuses the existing state")
assert(api.nvim_buf_get_lines(left.bufnr, 1, 2, false)[1] == "new", "reopen uses current data")
assert(listeners("KomadoTestRow") == 1 and listeners("KomadoTestHeading") == 2, "reopening restores listeners")

api.nvim_win_close(left.winid, true)
fire("KomadoTestRow")
settle()
assert(#calls == 2 and listeners("KomadoTestRow") == 0, "native close stops updates")
komado.open("left")
vim.cmd.tabnew()
vim.cmd.tabclose()
settle()
assert(listeners("KomadoTestRow") == 1, "tab changes keep exactly one active listener")
fire("KomadoTestRow")
assert(#calls == 3 and calls[3] == "new", "the latest row receives its event")
komado.close()
settle()
assert(listeners("KomadoTestHeading") == 0 and listeners("KomadoTestRow") == 0, "dispose removes every listener")

-- Nested update boundaries share immutable results. An event must reach the
-- affected child without re-evaluating a cached sibling on every redraw.
local version, sibling, visible = 0, 0, true
api.nvim_set_hl(0, "KomadoTestColor", { fg = 0x112233 })
komado.setup({
  root = {
    update = { "User", pattern = "KomadoTestParent" },
    Line({
      condition = function()
        return visible
      end,
      update = { "User", pattern = "KomadoTestChild" },
      provider = function()
        version = version + 1
        return "version " .. version
      end,
      hl = "KomadoTestColor",
    }),
    Line({
      update = { "User", pattern = "KomadoTestSibling" },
      hl = { force = true, fg = 0x888888 },
      {
        hl = { fg = 0x0000ff },
        provider = function()
          sibling = sibling + 1
          return "sibling " .. sibling
        end,
      },
    }),
  },
})
local nested = komado.open()
local function expect(lines)
  settle()
  local text = api.nvim_buf_get_lines(nested.bufnr, 0, -1, false)
  assert(vim.deep_equal(text, lines), "stale subtree: " .. vim.inspect(text))
end
local function color(i)
  local marks = api.nvim_buf_get_extmarks(nested.bufnr, require("komado.render").namespace(), 0, -1, { details = true })
  return api.nvim_get_hl(0, { name = marks[i][4].hl_group }).fg
end
komado.redraw()
expect({ "version 1", "sibling 1" })
assert(color(1) == 0x112233 and color(2) == 0x888888, "resolve named and forced inherited highlights")
fire("KomadoTestChild")
expect({ "version 2", "sibling 1" })
visible = false
fire("KomadoTestChild")
expect({ "sibling 1" })
visible = true
fire("KomadoTestChild")
expect({ "version 3", "sibling 1" })
fire("KomadoTestParent")
expect({ "version 3", "sibling 1" })
api.nvim_set_hl(0, "KomadoTestColor", { fg = 0x445566 })
api.nvim_exec_autocmds("ColorScheme", { modeline = false })
expect({ "version 4", "sibling 2" })
assert(color(1) == 0x445566 and color(2) == 0x888888, "refresh cached colors after a theme change")
komado.close()

-- Redraws can replace row contexts while keeping exactly the same keys.
local selected, visual, pressed
items = { "first", "second" }
komado.setup({
  mappings = { r = "run" },
  commands = {
    run = function(_, ctx)
      selected = ctx.ctx.item
    end,
    run_visual = function(_, contexts)
      visual = { contexts[1].ctx.item, contexts[2].ctx.item }
    end,
  },
  root = {
    mapped_list(function()
      return items
    end, function(item)
      return Line({
        mappings = {
          ["<CR>"] = "run",
          r = function()
            error("row overrode panel mapping")
          end,
        },
        { provider = item, mappings = { K = "run", x = "run" } },
      })
    end),
  },
})
local panel = komado.open({ focus = true })
local function mapping(lhs, mode)
  return vim.fn.maparg(lhs, mode or "n", false, true).callback
end
local function keys(lhs)
  api.nvim_feedkeys(api.nvim_replace_termcodes(lhs, true, false, true), "mx", false)
end
local enter, run, run_visual = mapping("<CR>"), mapping("r"), mapping("r", "x")
assert(enter and run and run_visual and mapping("x"), "install panel, row, segment and visual mappings")
items = { "new one", "new two" }
komado.redraw()
assert(enter == mapping("<CR>") and run == mapping("r") and run_visual == mapping("r", "x"), "reuse dispatchers")
for _, lhs in ipairs({ "<CR>", "x", "r" }) do
  selected = nil
  keys(lhs)
  assert(selected == "new one", "dispatch against the newest row")
end

keys("Vjr")
items = { "reordered" }
komado.redraw()
settle()
assert(vim.deep_equal(visual, { "new one", "new two" }), "preserve the selection across scheduled updates")
vim.keymap.set("n", "K", function()
  pressed = true
end, { buffer = panel.bufnr })
items = {}
komado.redraw()
assert(not mapping("<CR>") and not mapping("x"), "remove obsolete row and segment dispatchers")
assert(mapping("r") == run, "keep the panel command when its row disappears")
keys("K")
assert(pressed, "retiring a row leaves another plugin's replacement mapping intact")
items = { "back" }
komado.redraw()
keys("<CR>")
assert(selected == "back", "install the row dispatcher when the key comes back")
komado.close()
print("PASS: dynamic component listeners, hidden panels and mapping updates")
