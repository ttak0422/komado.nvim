-- Run in a fresh Neovim process from the repository root.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.columns, vim.o.lines = 180, 50
local komado = require("komado")
local Line = require("komado.dsl").Line
local utils = require("komado.utils")
local results = {}

local function measure(name, count, root)
  komado.setup({
    window = { size = 40, padding = 1 },
    mappings = { q = "close", n = "new", r = "refresh" },
    root = root,
  })
  komado.open()
  local times = {}
  for i = 1, count + 10 do
    local start = vim.uv.hrtime()
    komado.redraw()
    vim.cmd("redraw")
    local elapsed = (vim.uv.hrtime() - start) / 1e6
    if i > 10 then
      times[#times + 1] = elapsed
    end
  end
  komado.close()
  table.sort(times)
  local middle = (count + 1) / 2
  local median = (times[math.floor(middle)] + times[math.ceil(middle)]) / 2
  local p95 = times[math.ceil(count * 0.95)]
  print(("%-22s  median %7.3f ms  p95 %7.3f ms"):format(name, median, p95))
  results[name] = { median = median, p95 = p95 }
end

local function list(size, changing)
  local tick = 0
  local rows = utils.mapped_list(function()
    tick = tick + 1
    local items = {}
    for i = 1, size do
      local title = "Task " .. i
      items[i] = { title = changing and i == 3 and title .. " " .. tick or title, active = i % 2 == 1 }
    end
    return items
  end, function(item)
    return Line({
      mappings = { ["<CR>"] = "open", K = "detail" },
      { provider = item.title, hl = item.active and "Title" or "ErrorMsg" },
    })
  end)
  return {
    Line({ provider = "Agent Status", hl = "Title" }),
    {
      update = function()
        return changing
      end,
      rows,
    },
    utils.separator("-"),
    utils.vertical_align(),
    utils.center({ provider = "Komado" }),
  }
end

-- Fix both highlight groups in the header so changing rows must move between
-- them instead of updating a single shared highlight definition.
local function colors(size)
  local alternate = false
  local root = {
    init = function()
      alternate = not alternate
    end,
    Line({ provider = "Active", hl = "Title" }),
    Line({ provider = "Failed", hl = "ErrorMsg" }),
  }
  for i = 1, size do
    root[#root + 1] = Line({
      provider = "Row " .. i,
      hl = function()
        return alternate and "Title" or "ErrorMsg"
      end,
    })
  end
  return root
end

measure("10 cached rows", 500, list(10, false))
measure("300 cached rows", 250, list(300, false))
measure("1 of 10 rows changed", 400, list(10, true))
measure("500 rows recolored", 125, colors(500))
measure("Empty panel", 500, {})
return results
