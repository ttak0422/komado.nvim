local M = {}

-- Opening the horizontal splits first leaves both sidebars at full height.
local positions = { "top", "bottom", "left", "right" }
local fields = { "window", "mappings", "commands", "root", "collapsed", "initial" }

local function check_number(name, v, min)
  if v == nil then
    return
  end
  if type(v) ~= "number" or not (v >= min and v < math.huge) then
    error(("komado: window.%s must be a number >= %d (got %s)"):format(name, min, tostring(v)))
  end
end

local function normalize_size(size, horizontal, responsive)
  local unit = horizontal and "rows" or "columns"
  local other_unit = horizontal and "columns" or "rows"
  if size == nil then
    local default = horizontal and 10 or 40
    size = responsive and { ratio = 0.2, max = default } or default
  end
  if type(size) == "number" then
    size = { [unit] = size }
  end
  if type(size) ~= "table" or size[other_unit] ~= nil or (size[unit] == nil) == (size.ratio == nil) then
    error(("komado: window.size requires either '%s' or 'ratio'"):format(unit))
  end
  check_number("size." .. unit, size[unit], 1)
  if size.ratio ~= nil and (type(size.ratio) ~= "number" or not (size.ratio > 0 and size.ratio <= 1)) then
    error("komado: window.size.ratio must be in (0, 1]")
  end
  check_number("size.min", size.min, 1)
  check_number("size.max", size.max, 1)
  if size.min and size.max and size.min > size.max then
    error("komado: window.size.min must be <= max")
  end
  return { [unit] = size[unit], ratio = size.ratio, min = size.min, max = size.max }
end

local function collapsed_view(opts, spec, horizontal)
  for key, value in pairs(opts) do
    if key ~= "window" and key ~= "root" and key ~= "mappings" then
      error(("komado: unsupported collapsed option %q"):format(tostring(key)))
    end
    if type(value) ~= "table" then
      error(("komado: collapsed.%s must be a table"):format(key))
    end
  end
  local window = opts.window or {}
  for key in pairs(window) do
    if key ~= "size" then
      error("komado: collapsed.window only accepts size")
    end
  end
  return {
    id = spec.id,
    commands = spec.commands,
    mappings = opts.mappings or {},
    root = opts.root or {},
    window = {
      position = spec.window.position,
      sticky = spec.window.sticky,
      size = normalize_size(window.size == nil and 1 or window.size, horizontal),
      padding = 0,
    },
  }
end

---Normalize one panel without changing the caller's spec.
function M.normalize(opts, position)
  opts = opts or {}
  for _, key in ipairs(fields) do
    if key ~= "initial" and opts[key] ~= nil and type(opts[key]) ~= "table" then
      error(("komado: %s must be a table"):format(key))
    end
  end
  if opts.initial ~= nil and opts.initial ~= "expanded" and opts.initial ~= "collapsed" then
    error("komado: initial must be 'expanded' or 'collapsed'")
  end
  if opts.initial == "collapsed" and not opts.collapsed then
    error("komado: initial = 'collapsed' requires a collapsed view")
  end
  local window =
    vim.tbl_extend("keep", opts.window or {}, { position = position or "left", sticky = false, padding = 0 })
  if not vim.tbl_contains(positions, window.position) then
    error(
      ("komado: invalid window.position %q (expected left, right, top or bottom)"):format(tostring(window.position))
    )
  end
  if position and position ~= window.position then
    error(("komado: window.position conflicts with panels.%s"):format(position))
  end
  if type(window.sticky) ~= "boolean" then
    error(("komado: window.sticky must be a boolean (got %s)"):format(type(window.sticky)))
  end
  local horizontal = window.position == "top" or window.position == "bottom"
  window.size = normalize_size(window.size, horizontal, position ~= nil)
  check_number("padding", window.padding, 0)
  window.padding = math.floor(window.padding)
  local spec = {
    id = position or "global",
    initial = opts.initial or "expanded",
    window = window,
    mappings = opts.mappings or {},
    commands = opts.commands or {},
    root = opts.root or {},
  }
  if opts.collapsed then
    spec.collapsed = collapsed_view(opts.collapsed, spec, horizontal)
  end
  return spec
end

---Validate every panel before replacing a working configuration.
function M.panels(opts)
  if not opts or opts.panels == nil then
    return { M.normalize(opts) }
  end
  if type(opts.panels) ~= "table" or not next(opts.panels) then
    error("komado: panels must be a non-empty table keyed by position")
  end
  for _, key in ipairs(fields) do
    if opts[key] ~= nil then
      error(("komado: put '%s' inside each panel when using panels"):format(key))
    end
  end
  for position, panel in pairs(opts.panels) do
    if not vim.tbl_contains(positions, position) or type(panel) ~= "table" then
      error(("komado: invalid panel %q (expected a table at left, right, top or bottom)"):format(tostring(position)))
    end
  end
  local specs = {}
  for _, position in ipairs(positions) do
    if opts.panels[position] then
      specs[#specs + 1] = M.normalize(opts.panels[position], position)
    end
  end
  return specs
end

return M
