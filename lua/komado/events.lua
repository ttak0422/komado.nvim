local window = require("komado.window")
local M = {}

---Register an autocmd that invalidates the per-sidebar cache for `component` and schedules a redraw on the owning sidebar.
---Komado renders into a buffer, so re-rendering only happens when the sidebar is explicitly redrawn — hence the autocmd needs to trigger the redraw itself in addition to clearing the cache.
---@param component table
function M.register_update_autocmd(component)
  local panel = component._sidebar
  if not panel._augroup then
    panel._augroup = vim.api.nvim_create_augroup("Komado_update_" .. panel.spec.id, { clear = true })
  end
  local update = component.update
  local events, callback, pattern
  if type(update) == "string" then
    events = update
  else
    events = {}
    for _, e in ipairs(update) do
      events[#events + 1] = e
    end
    callback = update.callback
    pattern = update.pattern
  end

  local id = vim.api.nvim_create_autocmd(events, {
    group = panel._augroup,
    pattern = pattern,
    desc = "Komado update autocmd for " .. vim.inspect(component.id),
    callback = function(args)
      component._sidebar_cache = nil
      if not panel.open or not window.is_open(panel._state) then
        return
      end
      if callback then
        callback(component, args)
      end
      panel._on_update()
    end,
  })
  component._au_id = id
end

-- Rebuilding a mapped list retires whole subtrees, including their listeners.
-- Keep the owning panel's group, since other components still use it.
function M.release(component)
  local panel = component._sidebar
  if panel and panel._augroup then
    component:broadcast(function(child)
      if child._au_id then
        vim.api.nvim_del_autocmd(child._au_id)
        child._au_id = nil
      end
    end)
  end
end

function M.clear(panel)
  if panel._augroup then
    vim.api.nvim_del_augroup_by_id(panel._augroup)
    panel._augroup = nil
  end
  panel.root:broadcast(function(component)
    component._au_id = nil
    component._sidebar_cache = nil
  end)
end

return M
