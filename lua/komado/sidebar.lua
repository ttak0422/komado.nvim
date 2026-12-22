local Component = require("komado.component")
local events = require("komado.events")
local highlights = require("komado.highlights")
local render = require("komado.render")

---@class komado.Sidebar
---@field spec table
---@field open boolean  remains true while moving between tabs
---@field cursors table<integer, table<boolean, integer[]>>  cursor per tab and view
---@field _augroup integer?  component update listeners for this panel
---@field root komado.Component
---@field collapsed_root? komado.Component
---@field _state_id string?  current rendering state id, used by Component:_sidebar_key
---@field _state table?      current state being rendered (winid/bufnr/...)
---@field _updatable table[]
---@field _on_update fun()|nil  invoked by autocmd-driven updates to redraw
local Sidebar = {}
Sidebar.__index = Sidebar

local function build_root(panel, spec)
  local root = Component:new(spec.root, 1)
  root:broadcast(function(component)
    component._sidebar = panel
  end)
  return root
end

---Build both component trees before setup replaces the previous layout.
---@param spec table
---@return komado.Sidebar
function Sidebar.new(spec)
  local self = setmetatable({}, Sidebar)
  self.spec = spec
  self.open = false
  self.cursors = {}
  self._updatable = {}
  self._on_update = nil

  self.root = build_root(self, spec)
  if spec.collapsed then
    self.collapsed_root = build_root(self, spec.collapsed)
  end
  return self
end

function Sidebar:active_root()
  return self._state.collapsed and self.collapsed_root or self.root
end

function Sidebar:set_collapsed(collapsed)
  local st = self._state
  if st.collapsed ~= collapsed then
    -- The outgoing tree stops listening. It must re-evaluate when restored,
    -- since its update events may have fired while it was inactive.
    events.clear(self)
    st.spec = collapsed and self.spec.collapsed or self.spec
    st.collapsed = collapsed
  end
end

---Evaluate the component tree against the given state and produce render output.
---@param state table
---@return string[] lines
---@return table[] extmarks
---@return table line_meta
function Sidebar:eval(state)
  self._state_id = state.id
  self._state = state -- exposed to components (e.g. utils.separator)
  self._updatable = {}
  local height
  local width
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    height = vim.api.nvim_win_get_height(state.winid)
    width = vim.api.nvim_win_get_width(state.winid)
  end
  local padding = state.spec.window.padding or 0
  local content_width = width and math.max(0, width - padding * 2) or nil
  state._content_width = content_width
  -- Force a fresh root tree on every render so stale segments do not leak in when condition flips, while keeping _sidebar_cache (per state.id) intact.
  local root = self:active_root()
  rawset(root, "_tree", nil)
  root:_eval()
  root:freeze_cache()
  highlights.begin_render(state.id)
  return render.collect(root, { height = height, width = content_width, padding_left = padding })
end

return Sidebar
