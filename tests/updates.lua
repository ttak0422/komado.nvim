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
print("PASS: dynamic component listeners and hidden panel updates")
