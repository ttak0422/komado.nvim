local api = vim.api
local M = { panels = {} }
local prior_win = {} -- All panels share the last editing window in each tab.

local function get_context(self, row)
  if not row and self.winid and api.nvim_win_is_valid(self.winid) then
    row = api.nvim_win_get_cursor(self.winid)[1]
  end
  return self.line_meta[row]
end

function M.reset(panels)
  M.panels = panels
  prior_win = {}
end

function M.get_or_create(panel)
  if not panel._state then
    panel._state = {
      id = panel.spec.id,
      spec = panel.spec,
      line_meta = {},
      commands = vim.tbl_extend("keep", {}, panel.spec.commands),
      get_context = get_context,
    }
  end
  return panel._state
end

-- Check both identities. A file opener may already have replaced the buffer
-- in an owned window, or another split may display a copy of a panel buffer.
function M.is_panel_buffer(bufnr)
  for _, panel in ipairs(M.panels) do
    if panel._state and panel._state.bufnr == bufnr then
      return true
    end
  end
  return false
end

function M.is_panel(winid)
  for _, panel in ipairs(M.panels) do
    if panel._state and panel._state.winid == winid then
      return true
    end
  end
  return M.is_panel_buffer(api.nvim_win_get_buf(winid))
end

function M.set_prior_win(tabid, winid)
  prior_win[tabid] = winid
end

function M.get_prior_win(tabid)
  return prior_win[tabid]
end

local function is_editor(winid, tabid)
  return winid
    and api.nvim_win_is_valid(winid)
    and api.nvim_win_get_tabpage(winid) == tabid
    and not M.is_panel(winid)
    and vim.fn.win_gettype(winid) == ""
end

function M.remember_editor()
  local winid, tabid = api.nvim_get_current_win(), api.nvim_get_current_tabpage()
  if is_editor(winid, tabid) then
    prior_win[tabid] = winid
    return winid
  end
end

function M.provider_win()
  local tabid = api.nvim_get_current_tabpage()
  local current = M.remember_editor()
  if current then
    return current
  end
  if is_editor(prior_win[tabid], tabid) then
    return prior_win[tabid]
  end
  for _, winid in ipairs(api.nvim_tabpage_list_wins(tabid)) do
    if is_editor(winid, tabid) then
      return winid
    end
  end
end

function M.gc_tabs()
  local function prune(t)
    for tabid in pairs(t) do
      if not api.nvim_tabpage_is_valid(tabid) then
        t[tabid] = nil
      end
    end
  end
  prune(prior_win)
  for _, panel in ipairs(M.panels) do
    prune(panel.cursors)
  end
end

return M
