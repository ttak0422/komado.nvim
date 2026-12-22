# komado.nvim

Build interactive panels on the left, right, top and bottom of Neovim. Each
panel has its own Lua component tree, commands, mappings and update events.
Open any combination of panels and keep using the center for editing.

[Try the four-panel example](examples/panels.lua) for a file tree on the left,
agent sessions on the right, the current path above and quickfix entries below.

## Installation

Install `ttak0422/komado.nvim` with your plugin manager. For example, add this spec
to [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "ttak0422/komado.nvim" }
```

Use Neovim 0.11.4 or newer. CI tests 0.11.4, 0.12.5 and 0.12.6. No other
plugins are required.

## One panel

The original single-sidebar setup still works. Run this after loading the plugin.

```lua
local komado = require("komado")
local Column = require("komado.dsl").Column

komado.setup({
  window = { position = "left", size = 40, padding = 1 },
  mappings = {
    q = function()
      komado.close()
    end,
  },
  root = Column {
    { provider = "komado", hl = "Title" },
    {
      update = { "BufEnter", "BufFilePost" },
      provider = function()
        local name = vim.fn.expand("%:t")
        return name ~= "" and name or "[No Name]"
      end,
    },
  },
})

vim.keymap.set("n", "<leader>k", function()
  komado.toggle({ focus = true })
end, { desc = "Toggle komado" })
```

Press `<leader>k` to open and focus the sidebar, move with `j` / `k`, and press `q`
to close it. Use normal window commands such as `<C-w>p` to return to editing.
Komado installs no global mappings by default.

`provider` supplies a string or a function returning text, and `hl` sets its
highlight. `update` lists the events that refresh a component. Providers run in
the current tab's editing window, even while another panel has focus.

## Rows and columns

`Column` stacks its children vertically. `Row` joins them on one line without
adding spaces. The panel edge only determines where the window goes. Reuse
the same components in a one-column sidebar and a one-row strip above the editor.

```lua
local komado = require("komado")
local dsl = require("komado.dsl")
local Column, Row = dsl.Column, dsl.Row

local Running = { provider = "●", hl = "DiagnosticInfo" }
local Waiting = { provider = "◆", hl = "DiagnosticWarn" }
local Done = { provider = "✓", hl = "DiagnosticOk" }

komado.setup({
  panels = {
    right = { window = { size = 1 }, root = Column { Running, Waiting, Done } },
    top = { window = { size = 1 }, root = Row { Running, Waiting, Done } },
  },
})
komado.open()
```

Use `Column { Row { ... }, Row { ... } }` to compose several lines. A column
can also contain other columns. Hidden children and empty lists take no space.
Use `Row {}` for an intentional blank line. A row accepts inline components
and other rows. Place multi-line columns outside the row.

Existing `root = { Line { ... }, Line { ... } }` configurations still work.
`Line` is an alias for `Row`.

## Multiple panels

Put each definition under `panels.left`, `panels.right`, `panels.top` or
`panels.bottom`. Omit the edges you don't need. In this example, both panels
map Enter to `open`. The focused panel decides which command to run.

```lua
local komado = require("komado")
local Row = require("komado.dsl").Row

komado.setup({
  panels = {
    left = {
      window = { size = 24, sticky = true },
      root = Row { provider = "Open README.md" },
      mappings = { ["<CR>"] = "open" },
      commands = {
        open = function()
          vim.cmd.edit("README.md")
        end,
      },
    },
    bottom = {
      window = { size = 5 },
      root = Row { provider = "First quickfix entry" },
      mappings = { ["<CR>"] = "open" },
      commands = {
        open = function()
          if #vim.fn.getqflist() > 0 then
            vim.cmd.cfirst()
          end
        end,
      },
    },
  },
})

komado.open()
```

A string in a panel or row mapping looks up `commands[name](state, context)`
in that panel. The state exposes `id` (the edge), `winid`, `bufnr` and
`state:get_context(row)`. For example, a shared `q` mapping can call
`komado.close(state.id)` to close only its own panel.

Run [the full example](examples/panels.lua) from the repository root.

```sh
nvim -u NONE --cmd "set rtp+=." -c "luafile examples/panels.lua"
```

Press Enter to expand a directory, open a file, switch to an agent terminal or
jump to a quickfix entry. Use `r` to refresh and `q` to close the focused panel.
To include an existing agent terminal, run `:let b:komado_agent = 'Review'` in
Terminal-Normal mode and refresh the right panel. The example lists labeled
Neovim terminals and leaves their processes running when you close the panel.
Populate the bottom panel with a quickfix command such as
`:cgetexpr 'README.md:3:1:Example'`.

To migrate a single sidebar, move its `root`, `window`, `mappings` and `commands`
under one edge and remove `window.position`. Add other edges as needed. Keep the
original setup to switch back. Mixing the two forms raises an error and keeps
the current layout intact.

## Lua API

| Call | Effect |
| --- | --- |
| `komado.open("right", { focus = true })` | Open or focus the right panel. Focus stays where it is by default. |
| `komado.close("left")` | Close and delete the left panel buffer. Pass `{ keep_buffer = true }` as the second argument to reuse it. |
| `komado.toggle("bottom")` | Show or hide the bottom panel. |
| `komado.redraw("top")` | Render the top panel. Components with `update` reuse cached content until their event fires. |
| `komado.get_state("left")` | Return the left panel state, or `nil` if it has no buffer. |

You can also pass the edge in an options table, as in
`komado.open({ position = "right", focus = true })`.
Omit the edge to act on all configured panels. `toggle()` completes a partial
layout or closes a fully open one. `open()` and `get_state()` return a single
state for a single panel and a table keyed by edge for multiple panels.
`open({ focus = true })` focuses the first configured edge in the order top,
bottom, left, right.

Each open panel follows you across tabs with the same buffer and a separate
cursor per tab. The `KomadoWindowBeforeOpen`, `KomadoWindowAfterOpen`,
`KomadoWindowBeforeClose`, `KomadoWindowAfterClose`, `KomadoRenderPre` and
`KomadoRenderPost` User events include `args.data.position`. Tab switches skip
the window open and close events.

## Layout and file opening

- A number in `window.size` counts columns on the left and right, rows at the
  top and bottom. You can also use `{ columns = 32 }`, `{ rows = 6 }` or
  `{ ratio = 0.25, min = 4, max = 12 }`. Ratios use Neovim's `columns` or
  `lines` and follow editor resizes. The `panels` form defaults to 20% of
  that dimension, capped at 40 columns or 10 rows. Single-panel
  `window.position` accepts any edge and defaults to a 40-column left sidebar.
- Set `window.sticky = true` on a panel to keep it at its edge when opening
  other splits. Sticky sidebars take the full height. Sticky top and bottom
  panels span the space between them. This relies on Neovim window events
  and available space. The default is `false`.
- Add `mappings` to a `Row` or an individual component for actions. Mouse actions require an explicit
  `<LeftMouse>` mapping and Neovim mouse support to be enabled.
- Files opened in a panel (for example with `:edit`, Telescope, or LSP) move
  to the tab's last editing window after the opener finishes. If that window is
  unavailable, Komado uses another ordinary editing window or creates a split.
  It avoids replacing modified buffers, terminals, other panels, floating windows,
  and windows with `winfixbuf`. Background opens do not change your focus.
  Recovery uses buffer events. Commands that suppress autocommands can bypass it.

See [the sample configuration](examples/sample.lua) for buffer, Git, mark, and
clock sections, including row actions and automatic updates. The sample also
defines `:KomadoOpen` and related commands. The core plugin exposes a
[Lua API](lua/komado/init.lua).

## Development

Run the regression tests with your local Neovim installation.

```sh
nvim --headless -u NONE -i NONE -l tests/window_width.lua
nvim --headless -u NONE -i NONE -l tests/sticky.lua
nvim --headless -u NONE -i NONE -l tests/composition.lua
nvim --headless -u NONE -i NONE -l tests/file_opening.lua
nvim --headless -u NONE -i NONE -l tests/panels.lua
nvim --headless -u NONE -i NONE -l tests/panel_layout.lua
nvim --headless -u NONE -i NONE -l tests/panel_routing.lua
```

Set `TELESCOPE_RTP` and `PLENARY_RTP` to their plugin directories to also run
the real Telescope file and buffer selection tests. CI includes both with pinned
versions. The routing tests cover direct edits, buffer switches, LSP cursor
placement, safe split selection, tabs, terminal preservation, and background focus.
They use isolated Neovim instances without your configuration.

Run `nix flake check` for the configured lint and format checks.
