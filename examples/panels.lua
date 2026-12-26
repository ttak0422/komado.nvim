-- Run from the repository root with nvim -u NONE --cmd "set rtp+=." -c "luafile examples/panels.lua"
-- Use <CR> on an item, r to refresh a panel and q to close it.
-- To list an existing agent terminal, run :let b:komado_agent = 'Review' in
-- Terminal-Normal mode, then press r in the right panel.
local komado = require("komado")
local dsl = require("komado.dsl")
local Column, Row = dsl.Column, dsl.Row
local mapped_list = require("komado.utils").mapped_list
local api = vim.api

local mappings = {
  q = function(state)
    komado.close(state.id)
  end,
  r = function(state)
    komado.redraw(state.id)
  end,
}

-- Each list supplies its own implementation of "open". The header's update
-- events refresh the panel, and the uncached list also refreshes on r.
local function row(text, hl)
  return Row({ provider = text:gsub("[\r\n]", " "), hl = hl, mappings = { ["<CR>"] = "open" } })
end

local expanded = {}
local function files()
  local items = {}
  local function visit(dir, indent)
    for name, kind in vim.fs.dir(dir) do
      local path = vim.fs.joinpath(dir, name)
      local folder = kind == "directory"
      local prefix = folder and (expanded[path] and "▾ " or "▸ ") or "  "
      items[#items + 1] = { path = path, folder = folder, label = indent .. prefix .. name }
      if folder and expanded[path] then
        visit(path, indent .. "  ")
      end
    end
  end
  visit(vim.fn.getcwd(), "")
  return items
end

local function sessions()
  local items = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    local label = vim.b[buf].komado_agent
    if type(label) == "string" and api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "terminal" then
      items[#items + 1] = { buf = buf, label = label }
    end
  end
  return items
end

komado.setup({
  panels = {
    left = {
      window = { size = 24, sticky = true },
      mappings = mappings,
      commands = {
        open = function(_, ctx)
          local item = ctx.ctx.item
          if item.folder then
            expanded[item.path] = not expanded[item.path]
            komado.redraw("left")
          else
            vim.cmd.edit(vim.fn.fnameescape(item.path))
          end
        end,
      },
      root = Column({
        { provider = "Files", hl = "Title", update = "DirChanged" },
        mapped_list(files, function(item)
          return row(item.label, item.folder and "Directory" or nil)
        end),
      }),
    },
    right = {
      window = { size = 20, sticky = true },
      mappings = mappings,
      commands = {
        open = function(_, ctx)
          local buf = ctx.ctx.item.buf
          if not api.nvim_buf_is_loaded(buf) then
            komado.redraw("right")
            return
          end
          local win = vim.fn.bufwinid(buf)
          if win ~= -1 then
            api.nvim_set_current_win(win)
          else
            api.nvim_set_current_buf(buf)
          end
        end,
      },
      root = Column({
        { provider = "Agent sessions", hl = "Title", update = { "TermOpen", "TermClose", "BufDelete" } },
        mapped_list(sessions, function(item)
          return row(item.label)
        end),
      }),
    },
    bottom = {
      window = { size = 6, sticky = true },
      mappings = mappings,
      commands = {
        open = function(_, ctx)
          local entry = ctx.ctx
          -- A plugin may have replaced the list since the last render.
          if not vim.deep_equal(vim.fn.getqflist()[entry.index], entry.item) then
            komado.redraw("bottom")
          elseif entry.item.valid == 1 then
            vim.cmd.cc({ count = entry.index })
          end
        end,
      },
      root = Column({
        { provider = "Quickfix", hl = "Title", update = "QuickFixCmdPost" },
        mapped_list(function()
          return vim.fn.getqflist()
        end, function(item)
          local name = item.bufnr > 0 and vim.fn.bufname(item.bufnr) or ""
          return row(("%s:%d  %s"):format(name, item.lnum, item.text))
        end),
      }),
    },
    top = {
      window = { size = 1, sticky = true },
      mappings = mappings,
      root = Row({
        update = { "BufEnter", "BufFilePost", "DirChanged" },
        provider = function()
          local path = vim.fn.expand("%:~:."):gsub("[\r\n]", " ")
          return path ~= "" and path or "[No Name]"
        end,
      }),
    },
  },
})

komado.open()
