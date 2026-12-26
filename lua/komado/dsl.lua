local M = {}

---Compose children on one buffer line. Keep the input reusable in a Column.
---@generic T: table
---@param spec T
---@return T
function M.Row(spec)
  return vim.tbl_extend("force", spec or {}, { _kind = "line" })
end

---Stack children vertically. Each child can produce one or more rows.
---@generic T: table
---@param spec T
---@return T
function M.Column(spec)
  return vim.tbl_extend("force", spec or {}, { _kind = "column" })
end

M.Line = M.Row

return M
