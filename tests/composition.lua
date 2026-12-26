-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/composition.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local api = vim.api
local komado = require("komado")
local dsl = require("komado.dsl")
local utils = require("komado.utils")
local Row, Column = dsl.Row, dsl.Column

local function expect(state, lines)
  local actual = api.nvim_buf_get_lines(state.bufnr, 0, -1, false)
  assert(vim.deep_equal(actual, lines), "unexpected rows: " .. vim.inspect(actual))
end

local selected, waiting = nil, true
local function select_item(state, ctx)
  selected = { state.id, ctx.self_ref.label }
end
local function select_at(state, row, col, label)
  selected = nil
  api.nvim_set_current_win(state.winid)
  api.nvim_win_set_cursor(state.winid, { row, col })
  api.nvim_feedkeys("x", "mx", false)
  assert(vim.deep_equal(selected, { state.id, label }), "wrong component selected")
end

-- Reuse both the list and each component. Width and height are independent of composition.
local function indicator(label, mark, condition)
  return {
    static = { label = label },
    provider = mark,
    condition = condition,
    mappings = { x = "select" },
    hl = "Title",
  }
end
local indicators = {
  indicator("running", "●"),
  indicator("waiting", "◆", function()
    return waiting
  end),
  indicator("done", "✓"),
}
local commands = { select = select_item }
komado.setup({
  panels = {
    right = { window = { size = 1 }, root = Column(indicators), commands = commands },
    top = { window = { size = 1 }, root = Row(indicators), commands = commands },
  },
})
local panels = komado.open()
expect(panels.right, { "●", "◆", "✓" })
expect(panels.top, { "●◆✓" })
assert(api.nvim_win_get_width(panels.right.winid) == 1, "right panel uses one column")
assert(api.nvim_win_get_height(panels.top.winid) == 1, "top panel uses one row")
select_at(panels.right, 2, 0, "waiting")
select_at(panels.top, 1, #"●", "waiting")
waiting = false
komado.redraw()
expect(panels.right, { "●", "✓" })
expect(panels.top, { "●✓" })
select_at(panels.right, 2, 0, "done")
select_at(panels.top, 1, #"●", "done")
assert(not indicators._kind and not indicators[1]._kind, "composition must leave shared specs intact")

-- Groups, cached children and dynamic lists can contribute zero or more rows.
local items = { "one", "two" }
local calls = 0
komado.setup({
  window = { size = 10 },
  commands = commands,
  root = Column({
    Column({
      init = function(self)
        self.title = "List"
      end,
      {
        update = "DirChanged",
        provider = function(self)
          calls = calls + 1
          return self.title
        end,
      },
      Row({ Row({ { provider = "a" }, { provider = "b" } }), utils.horizontal_align(), { provider = "c" } }),
    }),
    Row({}),
    utils.mapped_list(function()
      return items
    end, function(item)
      return Row({ provider = item })
    end),
    { provider = "" },
    indicator("pair", { "first", "second" }),
    dsl.Line({ provider = "end" }),
  }),
})
local state = komado.open()
expect(state, { "List", "ab       c", "", "one", "two", "first", "second", "end" })
assert(state:get_context(5).ctx.item == "two", "mapped items keep their own context")
select_at(state, 7, 0, "pair")
items = {}
komado.redraw()
expect(state, { "List", "ab       c", "", "first", "second", "end" })
assert(calls == 1, "redraw must reuse the cached child")
assert(not pcall(komado.setup, { root = Row({ Column(indicators) }) }), "a Column needs its own lines")
assert(komado.get_state() == state and api.nvim_win_is_valid(state.winid), "invalid nesting must preserve the panel")
komado.close()
print("PASS: Row and Column composition, reuse, mappings and updates")
