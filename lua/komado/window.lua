local M = {}
local state_m = require("komado.state")
local api = vim.api

local columns = { kind = "row", dimension = "width", get = api.nvim_win_get_width, set = api.nvim_win_set_width }
local rows = { kind = "col", dimension = "height", get = api.nvim_win_get_height, set = api.nvim_win_set_height }
local edges = {
  left = { axis = columns, split = "left", inward = "right", first = true },
  right = { axis = columns, split = "right", inward = "left" },
  top = { axis = rows, split = "above", inward = "below", first = true },
  bottom = { axis = rows, split = "below", inward = "above" },
}

local function is_editor(winid, tabid, incoming_buf)
  if not winid or not api.nvim_win_is_valid(winid) or api.nvim_win_get_tabpage(winid) ~= tabid then
    return false
  end
  local buf = api.nvim_win_get_buf(winid)
  local config = api.nvim_win_get_config(winid)
  return not state_m.is_panel(winid)
    and vim.bo[buf].buftype == ""
    and (not vim.bo[buf].modified or buf == incoming_buf)
    and config.relative == ""
    and not config.external
    and not vim.wo[winid].previewwindow
    and (vim.fn.exists("+winfixbuf") == 0 or not vim.wo[winid].winfixbuf)
end

---Move a buffer opened in a panel into an editing window.
---Run after the opener finishes so its cursor/view changes travel with the buffer.
function M.restore_buffer(state, prior_win)
  local winid, panel_buf = state.winid, state.bufnr
  if not M.is_open(state) or not panel_buf or not api.nvim_buf_is_valid(panel_buf) then
    return
  end
  local buf = api.nvim_win_get_buf(winid)
  if buf == panel_buf then
    return
  end
  if state_m.is_panel_buffer(buf) then
    api.nvim_win_set_buf(winid, panel_buf)
    return
  end

  local tabid = api.nvim_win_get_tabpage(winid)
  local focused = api.nvim_get_current_win() == winid
  local view = api.nvim_win_call(winid, vim.fn.winsaveview)
  local target = prior_win or state_m.get_prior_win(tabid)
  if not is_editor(target, tabid, buf) then
    target = nil
    for _, candidate in ipairs(api.nvim_tabpage_list_wins(tabid)) do
      if is_editor(candidate, tabid, buf) then
        target = candidate
        break
      end
    end
  end

  -- Keep even bufhidden=wipe buffers displayed while restoring the panel.
  if target then
    api.nvim_win_set_buf(target, buf)
  else
    local edge = edges[state.spec.window.position]
    target = api.nvim_open_win(buf, false, { win = winid, split = edge.inward })
    M.refit(state)
  end
  api.nvim_win_call(target, function()
    vim.fn.winrestview(view)
  end)
  api.nvim_win_set_buf(winid, panel_buf)
  state_m.set_prior_win(tabid, target)
  if focused then
    api.nvim_set_current_win(target)
  end
end

local function apply_win_options(winid, axis)
  -- Set buffer-local values so a file replacing the panel inherits the
  -- editor's display options instead of Komado's.
  local wo = vim.wo[winid][0]
  wo.number = false
  wo.relativenumber = false
  wo.wrap = false
  wo.signcolumn = "no"
  wo.foldcolumn = "0"
  wo.list = false
  wo.spell = false
  wo.cursorline = true
  -- Preserve just the configured dimension during equalization.
  wo.winfixwidth = axis == columns
  wo.winfixheight = axis == rows
end

local function resolve_size(size, total)
  local base = size.ratio and math.floor(total * size.ratio) or size.columns or size.rows
  if size.min then
    base = math.max(base, size.min)
  end
  if size.max then
    base = math.min(base, size.max)
  end
  return math.max(1, math.floor(base))
end

function M.resolve_width(size)
  return resolve_size(size or { columns = 40 }, vim.o.columns)
end

local function configured_size(axis, size)
  if axis == columns then
    return M.resolve_width(size)
  end
  return resolve_size(size, vim.o.lines)
end

local function split_config(edge, size)
  return { split = edge.split, win = -1, [edge.axis.dimension] = size }
end

---Open at the outer edge without temporarily entering the panel.
function M.open(state, bufnr)
  local opts = state.spec.window
  local edge = edges[opts.position]
  local size = configured_size(edge.axis, opts.size)
  state.winid = api.nvim_open_win(bufnr, false, split_config(edge, size))
  apply_win_options(state.winid, edge.axis)
  state._sticky_size = edge.axis.get(state.winid)
  return state.winid
end

---Re-apply the configured size after the outer editor is resized.
function M.refit(state)
  if M.is_open(state) then
    local opts = state.spec.window
    local axis = edges[opts.position].axis
    pcall(axis.set, state.winid, configured_size(axis, opts.size))
    state._sticky_size = axis.get(state.winid)
  end
end

-- Only splits sharing the panel's row (or column) have the same space
-- available after moving it. Other splits, such as quickfix, must shrink.
local function adjacent_sizes(layout, winid, axis)
  local sizes = {}
  local function collect(node)
    if node[1] == "leaf" then
      if node[2] ~= winid then
        sizes[#sizes + 1] = { win = node[2], size = axis.get(node[2]) }
      end
    else
      for _, child in ipairs(node[2]) do
        collect(child)
      end
    end
  end
  local groups = layout[1] == axis.kind and { layout } or layout[2]
  for _, group in ipairs(groups) do
    if group[1] == axis.kind and vim.fn.index(group[2], { "leaf", winid }) >= 0 then
      collect(group)
      break
    end
  end
  return sizes
end

local function restore_sizes(sizes, axis)
  -- Free space before growing splits. Nested splits can share a boundary,
  -- so changing a later split can require a second pass.
  for _ = 1, 2 do
    for _, shrink in ipairs({ true, false }) do
      for _, item in ipairs(sizes) do
        local current = axis.get(item.win)
        if current ~= item.size and (current > item.size) == shrink then
          pcall(axis.set, item.win, item.size)
        end
      end
    end
  end
end

-- With sticky sidebars the top and bottom panels span only the middle.
-- Recognize that layout before moving anything, so perpendicular sticky
-- panels never take turns reclaiming the corners on every window event.
local function middle(layout, sticky)
  if layout[1] == "row" then
    local children = layout[2]
    local first = children[1][2] == sticky.left and 2 or 1
    local last = children[#children][2] == sticky.right and #children - 1 or #children
    if first == last then
      return children[first]
    end
  end
  return layout
end

local function ensure_position(sticky, position, size)
  local winid = sticky[position]
  local edge = edges[position]
  local axis = edge.axis
  local layout = vim.fn.winlayout()
  local target = axis == rows and middle(layout, sticky) or layout
  local kind, children = unpack(target)
  if kind == "leaf" or (kind == axis.kind and children[edge.first and 1 or #children][2] == winid) then
    return false
  end

  local sizes = adjacent_sizes(layout, winid, axis)
  -- Small screens may not accommodate another outer split.
  if not pcall(api.nvim_win_set_config, winid, split_config(edge, size)) then
    return false
  end
  restore_sizes(sizes, axis)
  return true
end

---Place horizontal panels first, then give sticky sidebars the full height.
function M.ensure_positions(states)
  local sticky = {}
  for _, state in ipairs(states) do
    local opts = state.spec.window
    local winid = state.winid
    if
      opts.sticky
      and M.is_open(state)
      and api.nvim_win_get_tabpage(winid) == api.nvim_get_current_tabpage()
      and api.nvim_win_get_buf(winid) == state.bufnr
    then
      local config = api.nvim_win_get_config(winid)
      if config.relative == "" and not config.external then
        sticky[opts.position] = winid
      end
    end
  end
  local changed = false
  -- States follow configuration order (top, bottom, left, right). A new
  -- split can shrink a nested panel before WinNew even fires, so use the
  -- size from the last settled layout when moving it back to its edge.
  for _, state in ipairs(states) do
    local position = state.spec.window.position
    if sticky[position] and ensure_position(sticky, position, state._sticky_size) then
      changed = true
    end
  end
  for _, state in ipairs(states) do
    local position = state.spec.window.position
    if sticky[position] then
      state._sticky_size = edges[position].axis.get(state.winid)
    end
  end
  return changed
end

---Close the window owned by the state, if any.
---Buffer is NOT deleted here; callers control buffer lifetime via buffer.delete.
---@param state table
function M.close(state)
  local winid = state.winid
  state.winid = nil
  if winid and api.nvim_win_is_valid(winid) then
    local layout = vim.fn.winlayout(api.nvim_tabpage_get_number(api.nvim_win_get_tabpage(winid)))
    if layout[1] == "leaf" and layout[2] == winid then
      -- The last ordinary split cannot be closed without closing its tab.
      -- Release it as an editor rather than leaving a copy of the panel.
      vim.wo[winid].winfixwidth = false
      vim.wo[winid].winfixheight = false
      api.nvim_win_set_buf(winid, api.nvim_create_buf(true, false))
    else
      pcall(api.nvim_win_close, winid, true)
    end
  end
end

function M.is_open(state)
  return state.winid ~= nil and api.nvim_win_is_valid(state.winid)
end

return M
