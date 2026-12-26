-- nvim -u NONE --cmd "set rtp+=." -c "luafile examples/collapse.lua"
-- Use <CR> or click a tab, the vertical Agent label or a count. Press q to collapse.
-- The tabs and session groups use sample data and need no external processes.
local komado = require("komado")
local dsl = require("komado.dsl")
local Column, Row = dsl.Column, dsl.Row
local utils = require("komado.utils")
local gap = utils.horizontal_align

local function collapse(state)
  komado.collapse(state.id)
end

local function toggle(state)
  komado.toggle_collapse(state.id)
end

-- Let the mouse press move focus and the cursor before acting on release.
local toggle_keys = { ["<CR>"] = "toggle", ["<LeftRelease>"] = "toggle" }
local pages = {
  { name = "Buffers", items = { "lua/komado/init.lua", "lua/komado/window.lua", "lua/komado/state.lua", "README.md" } },
  { name = "Symbols", items = { "open()", "expand()", "collapse()", "toggle_collapse()" } },
  { name = "Changes", items = { "M  lua/komado/init.lua", "A  examples/collapse.lua" } },
}
local selected = 1
local tabs = {}
for i, page in ipairs(pages) do
  tabs[i] = {
    static = { index = i },
    provider = ("  %s %d  "):format(page.name, #page.items),
    hl = function()
      return i == selected and "CurSearch" or "TabLine"
    end,
    mappings = { ["<CR>"] = "select", ["<LeftRelease>"] = "select" },
  }
end
table.insert(tabs, gap())
table.insert(tabs, {
  provider = function()
    return komado.get_state("top").collapsed and " ▾ " or " ▴ "
  end,
  hl = "Title",
  mappings = toggle_keys,
})
local tabbar = Row(tabs)

local function select_tab(state, ctx)
  local index = ctx.self_ref.index
  if index == selected then
    return toggle(state)
  end
  selected = index
  if state.collapsed then
    komado.expand(state.id)
  else
    komado.redraw(state.id)
  end
end

local function indent(item)
  return "    " .. item
end

-- Both views use the same session data. Every letter of Agent runs the same command.
local groups = {
  { name = "● Running", hl = "DiagnosticInfo", items = { "Layout review", "Resize tests" } },
  { name = "◆ Waiting", hl = "DiagnosticWarn", items = { "Approve changes" } },
  { name = "✓ Done", hl = "DiagnosticOk", items = { "File tree", "Tab switching", "Quickfix routing" } },
}
local rail = { utils.vertical("Agent", { hl = "Title", mappings = toggle_keys }) }
local sessions = {
  Row({ hl = "Title", mappings = toggle_keys, { provider = "  Agent sessions" }, gap(), { provider = "›  " } }),
}
for _, group in ipairs(groups) do
  local count = tostring(#group.items)
  table.insert(rail, Row({}))
  table.insert(rail, { provider = count, hl = group.hl, mappings = toggle_keys })
  table.insert(sessions, Row({}))
  table.insert(sessions, Row({ hl = group.hl, { provider = "  " .. group.name }, gap(), { provider = count .. "  " } }))
  table.insert(sessions, { provider = vim.tbl_map(indent, group.items) })
end

komado.setup({
  panels = {
    top = {
      initial = "collapsed",
      window = { size = 5, sticky = true },
      commands = { select = select_tab, toggle = toggle },
      mappings = { q = collapse },
      root = Column({
        tabbar,
        {
          provider = function()
            return vim.tbl_map(indent, pages[selected].items)
          end,
        },
      }),
      collapsed = { window = { size = 1 }, root = tabbar },
    },
    right = {
      initial = "collapsed",
      window = { size = 23, sticky = true },
      commands = { toggle = toggle },
      mappings = { q = collapse },
      root = Column(sessions),
      collapsed = { window = { size = 1 }, root = Column(rail) },
    },
  },
})

komado.open()
