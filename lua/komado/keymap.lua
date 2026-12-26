local M = {}

local function each_lhs(lhs, fn)
  if type(lhs) == "table" then
    for _, one in ipairs(lhs) do
      if type(one) == "string" then
        fn(one)
      end
    end
  elseif type(lhs) == "string" then
    fn(lhs)
  end
end

local function iter_mappings(ctx, fn)
  local mappings = ctx and ctx.mappings
  if type(mappings) ~= "table" then
    return
  end

  for key, spec in pairs(mappings) do
    if type(key) == "table" or type(spec) == "function" or type(spec) == "string" then
      fn(key, spec)
    elseif type(spec) == "table" then
      fn(spec.lhs or key, spec.callback or spec[1])
    end
  end
end

local function find_line_rhs(ctx, lhs)
  local found
  iter_mappings(ctx, function(candidate_lhs, rhs)
    if found then
      return
    end
    each_lhs(candidate_lhs, function(one)
      if one == lhs then
        found = rhs
      end
    end)
  end)
  if found then
    return found
  end
  return nil
end

local function segment_at_col(ctx, col)
  if not ctx or not col then
    return nil
  end
  for _, seg in ipairs(ctx.segments or {}) do
    if col >= seg.col and col < seg.end_col then
      return seg
    end
  end
  return nil
end

local function has_segment_mapping(ctx, lhs)
  if not ctx then
    return false
  end
  for _, seg in ipairs(ctx.segments or {}) do
    if find_line_rhs(seg, lhs) then
      return true
    end
  end
  return false
end

local function invoke_rhs(state, rhs, ctx)
  if type(rhs) == "string" then
    local fn = state.commands[rhs]
    if not fn then
      vim.notify("komado: unknown command " .. rhs, vim.log.levels.WARN)
      return
    end
    fn(state, ctx)
  elseif type(rhs) == "function" then
    rhs(ctx and ctx.self_ref, ctx)
  end
end

local function dispatch_line_mapping(state, lhs, ctx, col)
  ctx = ctx or state:get_context()
  if col then
    if has_segment_mapping(ctx, lhs) then
      local seg = segment_at_col(ctx, col)
      local seg_rhs = find_line_rhs(seg, lhs)
      if seg_rhs then
        invoke_rhs(state, seg_rhs, seg)
      end
      return
    end
  end
  local rhs = find_line_rhs(ctx, lhs)
  if rhs then
    invoke_rhs(state, rhs, ctx)
  end
end

local function byte_col_at_display_col(line, display_col)
  display_col = math.max(0, display_col or 0)
  for char = 1, vim.fn.strchars(line) do
    if display_col < vim.fn.strdisplaywidth(vim.fn.strcharpart(line, 0, char)) then
      return vim.fn.byteidx(line, char - 1)
    end
  end
  return #line
end

local function cursor_col(state)
  if not state.winid or not vim.api.nvim_win_is_valid(state.winid) then
    return nil
  end
  local ok, pos = pcall(vim.api.nvim_win_get_cursor, state.winid)
  if not ok then
    return nil
  end
  return pos[2]
end

---Mouse variant of the row-local mapping dispatcher.
---Bound to `<LeftMouse>` so the action fires at button-down time (matching common UI expectations) rather than on release.
---Because mapping `<LeftMouse>` steals Neovim's default "cursor-to-click" behaviour, we recover the click target via `vim.fn.getmousepos()` and move the cursor explicitly for visual feedback.
local function dispatch_select_at_mouse(state)
  local mp = vim.fn.getmousepos()
  if not mp or mp.winid ~= state.winid then
    return
  end
  local row = mp.line
  if not row or row < 1 then
    return
  end
  local line = vim.api.nvim_buf_get_lines(state.bufnr, row - 1, row, false)[1] or ""
  local col = byte_col_at_display_col(line, (mp.column or 1) - 1)
  pcall(vim.api.nvim_win_set_cursor, state.winid, { row, col })
  dispatch_line_mapping(state, "<LeftMouse>", state.line_meta[row], col)
end

local function collect_visual_rows()
  local s = vim.fn.getpos("v")[2]
  local e = vim.fn.getpos(".")[2]
  if s > e then
    s, e = e, s
  end
  local rows = {}
  for r = s, e do
    rows[#rows + 1] = r
  end
  return rows
end

local function gather_contexts(state, rows)
  local ctxs = {}
  for _, r in ipairs(rows) do
    local c = state.line_meta[r]
    if c then
      ctxs[#ctxs + 1] = c
    end
  end
  return ctxs
end

local row_action = {}

local function normal_handler(state, lhs, rhs)
  if rhs == row_action then
    if lhs == "<LeftMouse>" then
      return function()
        dispatch_select_at_mouse(state)
      end
    end
    return function()
      dispatch_line_mapping(state, lhs, nil, cursor_col(state))
    end
  end

  return function()
    local fn = type(rhs) == "string" and state.commands[rhs] or rhs
    if type(fn) ~= "function" then
      vim.notify("komado: unknown command " .. rhs, vim.log.levels.WARN)
      return
    end
    fn(state, state:get_context())
  end
end

local function visual_handler(state, fn)
  return function()
    -- A redraw can reorder the list while the selection is being dismissed.
    local contexts = gather_contexts(state, collect_visual_rows())
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
    vim.schedule(function()
      fn(state, contexts)
    end)
  end
end

local function reconcile(state, mode, wanted)
  local installed = state._keymaps[mode]
  for lhs, entry in pairs(installed) do
    if not wanted[lhs] then
      -- An integration may have rebound the same lhs after the panel opened.
      vim.api.nvim_buf_call(state.bufnr, function()
        local mapping = vim.fn.maparg(lhs, mode, false, true)
        if mapping.buffer == 1 and mapping.callback == entry.callback then
          vim.keymap.del(mode, lhs, { buffer = state.bufnr })
        end
      end)
      installed[lhs] = nil
    end
  end
  for lhs, rhs in pairs(wanted) do
    if not installed[lhs] or installed[lhs].rhs ~= rhs then
      local callback = mode == "x" and visual_handler(state, rhs) or normal_handler(state, lhs, rhs)
      vim.keymap.set(mode, lhs, callback, {
        buffer = state.bufnr,
        nowait = true,
        silent = true,
        desc = "komado " .. lhs .. (mode == "x" and " (visual)" or ""),
      })
      installed[lhs] = { rhs = rhs, callback = callback }
    end
  end
end

---Row dispatchers look up the latest context when invoked, so refreshing a
---row only needs a new mapping when the available keys themselves change.
---@param state table
function M.attach(state)
  local bufnr = state.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if not state._keymaps or state._keymaps.bufnr ~= bufnr then
    state._keymaps = { bufnr = bufnr, n = {}, x = {} }
  end

  local normal, visual = {}, {}
  local function add_row_key(lhs)
    normal[lhs] = row_action
  end
  local function collect(lhs)
    each_lhs(lhs, add_row_key)
  end
  for _, ctx in pairs(state.line_meta or {}) do
    iter_mappings(ctx, collect)
    for _, seg in ipairs(ctx.segments or {}) do
      iter_mappings(seg, collect)
    end
  end

  -- Panel commands override row actions. Only named commands with an
  -- explicit visual companion are promoted to Visual mode.
  for lhs, rhs in pairs(state.spec.mappings or {}) do
    if type(rhs) == "string" or type(rhs) == "function" then
      normal[lhs] = rhs
    end
    if type(rhs) == "string" and type(state.commands[rhs .. "_visual"]) == "function" then
      visual[lhs] = state.commands[rhs .. "_visual"]
    end
  end
  reconcile(state, "n", normal)
  reconcile(state, "x", visual)
end

return M
