local api = vim.api
local config = require("komado.config")
local state = require("komado.state")
local Sidebar = require("komado.sidebar")
local buffer = require("komado.buffer")
local window = require("komado.window")
local keymap = require("komado.keymap")
local render = require("komado.render")
local events = require("komado.events")
local highlights = require("komado.highlights")

local M = {}

local function fire(panel, pattern, data)
  data.position = panel.spec.window.position
  if data.collapsed == nil then
    data.collapsed = panel._state.collapsed
  end
  pcall(api.nvim_exec_autocmds, "User", { pattern = pattern, modeline = false, data = data })
end

local function redraw(panel)
  local st = panel._state
  if not st or not st.bufnr or not api.nvim_buf_is_valid(st.bufnr) then
    return
  end
  st.redraw_pending = nil
  fire(panel, "KomadoRenderPre", { bufnr = st.bufnr })

  -- Evaluate providers in the editing window even when a different panel has focus.
  local lines, extmarks, line_meta
  local function evaluate()
    lines, extmarks, line_meta = panel:eval(st)
  end
  local target = state.provider_win()
  if target then
    api.nvim_win_call(target, evaluate)
  else
    evaluate()
  end
  st.line_meta = line_meta
  render.flush(st.bufnr, lines, extmarks)
  keymap.attach(st)
  fire(panel, "KomadoRenderPost", { bufnr = st.bufnr, n_lines = #lines })
end

local function schedule_redraw(panel)
  local st = panel._state
  if not st or not window.is_open(st) or st.redraw_pending == st.winid then
    return
  end
  local winid = st.winid
  st.redraw_pending = winid
  vim.schedule(function()
    if st.redraw_pending == winid then
      st.redraw_pending = nil
      if panel._state == st and st.winid == winid and window.is_open(st) then
        redraw(panel)
      end
    end
  end)
end

local function redraw_visible()
  for _, panel in ipairs(state.panels) do
    schedule_redraw(panel)
  end
end

local function dispose(panel)
  events.clear(panel)
  buffer.delete(panel._state)
  panel._state = nil
end

local function open_windows(panels, opened, silent, mode)
  for _, panel in ipairs(panels) do
    if not panel._state or not window.is_open(panel._state) then
      opened[panel] = {
        state = panel._state,
        open = panel.open,
        collapsed = panel._state and panel._state.collapsed,
      }
      local st = state.get_or_create(panel)
      -- A tab change reattaches the view that was visible on the old tab.
      if not silent then
        panel:set_collapsed((mode or panel.spec.initial) == "collapsed")
      end
      local bufnr = buffer.get_or_create(st)
      if not silent then
        fire(panel, "KomadoWindowBeforeOpen", { bufnr = bufnr })
      end
      window.open(st, bufnr)
      panel.open = true
    end
  end
end

local function apply_layout(panels, focus, silent, mode, opened, changed)
  open_windows(panels, opened, silent, mode)
  -- Only switch existing views after all new splits fit. Keep the same
  -- window and buffer so changing views doesn't generate open/close events.
  if mode then
    local collapsed = mode == "collapsed"
    for _, panel in ipairs(panels) do
      local st = panel._state
      if st.collapsed ~= collapsed then
        window.restore_buffer(st)
        state.save_cursor(panel)
        changed[panel] = st.collapsed
        panel:set_collapsed(collapsed)
        window.refit(st)
      end
    end
  end

  if focus then
    api.nvim_set_current_win(panels[1]._state.winid)
  end
  for _, panel in ipairs(panels) do
    redraw(panel)
    if opened[panel] or changed[panel] ~= nil then
      state.restore_cursor(panel)
    end
  end
end

local function attach(panels, focus, silent, mode)
  state.remember_editor()
  local previous = api.nvim_get_current_win()
  local opened, changed = {}, {}
  local ok, err = pcall(apply_layout, panels, focus, silent, mode, opened, changed)
  if not ok then
    -- A split can fail to fit, or a new view's provider can throw. Restore
    -- the previous layout before re-evaluating its width-sensitive content.
    for panel, prior in pairs(opened) do
      window.close(panel._state)
      panel.open = prior.open
      if prior.state then
        panel:set_collapsed(prior.collapsed)
      else
        dispose(panel)
      end
    end
    for panel, collapsed in pairs(changed) do
      panel:set_collapsed(collapsed)
      window.refit(panel._state)
    end
    if focus and api.nvim_win_is_valid(previous) then
      api.nvim_set_current_win(previous)
    end
    for panel in pairs(changed) do
      -- A second provider failure must not mask the original error.
      if pcall(redraw, panel) then
        state.restore_cursor(panel)
      end
    end
    error(err, 0)
  end
  if not silent then
    for _, panel in ipairs(panels) do
      local st = panel._state
      if opened[panel] then
        fire(panel, "KomadoWindowAfterOpen", { bufnr = st.bufnr, winid = st.winid })
      end
    end
  end
end

-- TabLeave detaches the split but keeps the buffer and the intent to reopen.
local function detach(panel, silent)
  local st = panel._state
  window.restore_buffer(st)
  if window.is_open(st) then
    state.save_cursor(panel)
  end
  if not silent then
    fire(panel, "KomadoWindowBeforeClose", { bufnr = st.bufnr, winid = st.winid })
  end
  local focused = st.winid == api.nvim_get_current_win()
  window.close(st)
  if focused and not silent and state.is_panel(api.nvim_get_current_win()) then
    -- Closing a sidebar may put focus in an adjacent top or bottom panel.
    local editor = state.provider_win()
    if editor then
      api.nvim_set_current_win(editor)
    end
  end
end

local function schedule_restore(panel)
  local st = panel._state
  if
    not st
    or not window.is_open(st)
    or st.restore_pending == st.winid
    or api.nvim_win_get_buf(st.winid) == st.bufnr
  then
    return
  end
  local winid = st.winid
  local prior = state.get_prior_win(api.nvim_win_get_tabpage(winid))
  st.restore_pending = winid
  vim.schedule(function()
    if panel._state == st and st.winid == winid then
      st.restore_pending = nil
      window.restore_buffer(st, prior)
    end
  end)
end

local function ensure_lifecycle_autocmds(panels)
  local group = api.nvim_create_augroup("Komado_lifecycle", { clear = true })
  local function on(names, callback, pattern)
    api.nvim_create_autocmd(names, { group = group, callback = callback, pattern = pattern })
  end

  on("WinLeave", function()
    state.remember_editor()
  end)
  on({ "BufEnter", "BufWinEnter" }, function()
    for _, panel in ipairs(state.panels) do
      schedule_restore(panel)
    end
  end)
  on("WinClosed", function(args)
    local winid = tonumber(args.match)
    for _, panel in ipairs(panels) do
      local st = panel._state
      if st and st.winid == winid then
        -- :tabclose can emit WinClosed before TabLeave. Allow detach to
        -- relinquish the old window before treating this as a manual close.
        vim.schedule(function()
          if panel._state == st and st.winid == winid and not window.is_open(st) then
            panel.open = false
            st.winid = nil
          end
        end)
        return
      end
    end
  end)
  on("TabClosed", state.gc_tabs)
  on("TabLeave", function()
    for _, panel in ipairs(state.panels) do
      if panel.open then
        detach(panel, true)
      end
    end
  end)
  on("TabEnter", function()
    local active = vim.tbl_filter(function(panel)
      return panel.open
    end, panels)
    if #active > 0 then
      attach(active, false, true)
    end
  end)
  on("VimResized", function()
    for _, panel in ipairs(state.panels) do
      if panel.open then
        window.refit(panel._state)
      end
    end
    redraw_visible()
  end)
  on("WinResized", redraw_visible)
  on("ColorScheme", function()
    highlights.invalidate()
    redraw_visible()
  end)

  if vim.iter(panels):any(function(panel)
    return panel.spec.window.sticky
  end) then
    local pending
    local function schedule_position()
      local tab = api.nvim_get_current_tabpage()
      if pending == tab then
        return
      end
      -- Layout is shared. Let the opener finish, then reconcile every sticky
      -- edge in one pass, using only windows that still belong to this tab.
      pending = tab
      vim.schedule(function()
        if pending ~= tab then
          return
        end
        pending = nil
        if api.nvim_get_current_tabpage() ~= tab or state.panels ~= panels then
          return
        end
        local states = {}
        for _, panel in ipairs(state.panels) do
          if panel.open then
            states[#states + 1] = panel._state
          end
        end
        if window.ensure_positions(states) then
          redraw_visible()
        end
      end)
    end
    on({ "WinNew", "WinResized", "WinEnter" }, schedule_position)
    -- A list opened inside QuickFixCmdPost can skip nested window events.
    on("FileType", schedule_position, "qf")
  end
end

---Configure a single panel or a set keyed by left, right, top and bottom.
function M.setup(opts)
  local panels = {}
  for _, spec in ipairs(config.panels(opts)) do
    local panel = Sidebar.new(spec)
    panel._on_update = function()
      schedule_redraw(panel)
    end
    panels[#panels + 1] = panel
  end
  M.close()
  state.reset(panels)
  ensure_lifecycle_autocmds(panels)
end

local function find_panel(position)
  for _, panel in ipairs(state.panels) do
    if panel.spec.window.position == position or panel.spec.id == position then
      return panel
    end
  end
end

-- Preserve open(opts), close(opts) and toggle(opts) for single-panel setups.
local function select_panels(position, opts)
  if type(position) == "table" then
    opts, position = position, position.position
  end
  if position == nil then
    return state.panels, opts or {}
  end
  local panel = find_panel(position)
  if not panel then
    error(("komado: no panel configured at %q"):format(tostring(position)))
  end
  return { panel }, opts or {}
end

local function show(panels, options, mode)
  if #panels == 0 then
    error("komado: call komado.setup first")
  end
  attach(panels, options.focus, false, mode)
  if #panels == 1 then
    return panels[1]._state
  end
  return M.get_state()
end

---Show hidden panels in their initial view and keep visible panels as they are.
---@param position? string|table
---@param opts? {focus?: boolean}
function M.open(position, opts)
  local panels, options = select_panels(position, opts)
  return show(panels, options)
end

---Show the expanded view even if the panel normally opens collapsed.
function M.expand(position, opts)
  local panels, options = select_panels(position, opts)
  return show(panels, options, "expanded")
end

---@param position? string|table
---@param opts? {keep_buffer?: boolean}
function M.close(position, opts)
  local panels, options = select_panels(position, opts)
  for _, panel in ipairs(panels) do
    local st = panel._state
    if st then
      detach(panel, false)
      panel.open = false
      if not options.keep_buffer then
        dispose(panel)
      end
      fire(panel, "KomadoWindowAfterClose", { collapsed = st.collapsed })
    end
  end
end

---Use the compact view when configured. Otherwise release the split.
function M.collapse(position, opts)
  local panels, options = select_panels(position, opts)
  local compact, hide = {}, {}
  for _, panel in ipairs(panels) do
    if panel.spec.collapsed then
      compact[#compact + 1] = panel
    else
      hide[#hide + 1] = panel
    end
  end
  if #compact > 0 then
    attach(compact, options.focus, false, "collapsed")
  end
  for _, panel in ipairs(hide) do
    M.close(panel.spec.window.position, options)
  end
  return M.get_state(#panels == 1 and panels[1].spec.window.position or nil)
end

---Expand a hidden, collapsed or mixed layout. Collapse a fully expanded one.
function M.toggle_collapse(position, opts)
  local panels = select_panels(position, opts)
  for _, panel in ipairs(panels) do
    local st = panel._state
    if not st or not window.is_open(st) or st.collapsed then
      return M.expand(position, opts)
    end
  end
  return M.collapse(position, opts)
end

---Toggle one panel, or show all unless the entire layout is already open.
function M.toggle(position, opts)
  local panels = select_panels(position, opts)
  for _, panel in ipairs(panels) do
    if not panel._state or not window.is_open(panel._state) then
      return M.open(position, opts)
    end
  end
  M.close(position)
end

function M.redraw(position)
  local panels = select_panels(position)
  for _, panel in ipairs(panels) do
    redraw(panel)
  end
end

function M.get_state(position)
  if position ~= nil then
    local panel = find_panel(position)
    return panel and panel._state
  end
  if #state.panels <= 1 then
    return state.panels[1] and state.panels[1]._state
  end
  local states = {}
  for _, panel in ipairs(state.panels) do
    states[panel.spec.window.position] = panel._state
  end
  return states
end

return M
