if vim.loader then
  vim.loader.enable()
end

-- start prelude: goda-pm.vim (dpp.vim の後継。設定は ~/.config/nvim/goda-pm の Go)
local goda_pm_base = vim.fn.expand("~/.cache/goda-pm")

-- goda-pm の git protocol と同じ場所に置く (TOML にも書いてあるので
-- 以後はほかのプラグインと一緒に更新される)。無ければ clone する。
local function goda_pm_init_plugin(repo)
  local dir = goda_pm_base .. "/repos/github.com/" .. repo
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.system({ "git", "clone", "--depth", "1", "https://github.com/" .. repo, dir })
    if vim.v.shell_error ~= 0 then
      error("goda-pm: failed to clone " .. repo)
    end
  end
  vim.opt.runtimepath:prepend(dir)
end

goda_pm_init_plugin("Shougo/goda-pm.vim")

local goda_pm = require("goda_pm")
-- end prelude

-- TOML と goda-pm/ は $BASE_DIR からの相対で書いている。
vim.env.BASE_DIR = vim.fn.stdpath("config")

vim.opt.runtimepath:prepend("/home/coma/.ghq/github.com/Comamoca/goda-hello")
vim.opt.runtimepath:prepend("/home/coma/.ghq/github.com/Comamoca/goda-kensaku")

if goda_pm.load_state(goda_pm_base) then
  -- state が無い (古い) ときは、作るのに goda.vim と goda-pm-ext-lazy.vim が要る。
  goda_pm_init_plugin("Shougo/goda.vim")
  goda_pm_init_plugin("Shougo/goda-pm-ext-lazy.vim")

  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      vim.notify("goda-pm: Rebuilding plugin state cache...", vim.log.levels.INFO)
      goda_pm.make_state(goda_pm_base)
    end,
  })
end

vim.api.nvim_create_autocmd("User", {
  pattern = "GodaPm:makeStatePost",
  callback = function()
    vim.notify("goda-pm make_state() is done; restart Neovim")
  end,
})

-- TOML / hooks / goda-pm の Go 設定を保存したら state を作り直す。
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = { "*.toml", "*.go", "go.mod" },
  callback = function()
    local ok, changed = pcall(goda_pm.check_files, goda_pm_base)
    if ok and not vim.tbl_isempty(changed) then
      goda_pm.make_state(goda_pm_base)
    end
  end,
})

---------------------------------------------------------

vim.opt.runtimepath:append(vim.fn.expand("~/.config/nvim"))
-- nvim-treesitter install_dir must be in rtp before lazy loading
vim.opt.runtimepath:prepend(vim.fn.stdpath("data") .. "/site")
-- Nix-managed nvim-treesitter: all parsers (326) + queries bundled via symlinkJoin
vim.opt.runtimepath:prepend(vim.fn.expand("~/.cache/dpp/_generated/nvim-treesitter"))

vim.api.nvim_create_autocmd("BufRead", {
  pattern = "*.ab",
  command = "set filetype=amber",
})

vim.api.nvim_create_autocmd("BufRead", {
  pattern = "*.astro",
  command = "set filetype=astro",
})

vim.api.nvim_create_autocmd("BufRead", {
  pattern = "*.mbt",
  callback = function()
    vim.bo.filetype = "moonbit"

    local quickrun_config = vim.g.quickrun_config
    local moonbit = vim.fn["moonbit_settings#moonbit_quickrun"]()

    -- Vim scriptとLua間で辞書型/table型を操作するのが上手くいかない
    vim.g.quickrun_config["moonbit"] = moonbit
    vim.print(vim.g.quickrun_config)
  end,
})

vim.api.nvim_create_autocmd("BufRead", {
  pattern = "rebar.config",
  command = "set filetype=erlang",
})

vim.cmd("filetype indent plugin on")
vim.cmd("syntax on")

vim.api.nvim_create_user_command("GodaPmInstall", "call goda_pm#async_ext_action('installer', 'install')", { nargs = 0 })
vim.api.nvim_create_user_command("GodaPmUpdate", "call goda_pm#async_ext_action('installer', 'update')", { nargs = 0 })
vim.api.nvim_create_user_command("GodaPmMakeState", function()
  goda_pm.make_state(goda_pm_base)
end, { nargs = 0 })

-- Install treesitter parsers with new API
vim.api.nvim_create_user_command("TSInstallParsers", function(args)
  local parsers = vim.split(args.args, " ", { trimempty = true })
  if #parsers == 0 then
    parsers = { "c", "lua", "vim", "vimdoc", "query", "gleam" }
  end
  require("nvim-treesitter").install(parsers)
end, {
  nargs = "*",
  desc = "Install treesitter parsers",
})

vim.api.nvim_create_autocmd({ "BufRead", "CursorHold", "InsertEnter" }, {
  callback = function()
    vim.opt.clipboard = "unnamedplus"
    require("configs/keymap")
  end,
})

vim.cmd("inoremap jj <C-[>")
vim.cmd("nnoremap <C-[><C-[> <cmd>noh<CR>")
vim.cmd("nnoremap sv <cmd>vs<CR>")
vim.cmd("nnoremap s <C-w>")
vim.cmd("set ignorecase")
vim.cmd("set termguicolors")

vim.cmd("au FileType * setlocal formatoptions-=r")
vim.cmd("au FileType * setlocal formatoptions-=o")
vim.cmd("au FileType *.hx set ft=haxe")

vim.cmd("au BufRead .denoflare set filetype=json")

vim.opt.laststatus = 3
vim.opt.cursorline = true

vim.cmd("set completeopt+=noinsert")

vim.keymap.set("n", "<leader>k", function()
  print("Hop!")
end)

vim.cmd([[const mapleader = " "]])

vim.opt.runtimepath:append(vim.fn.expand("~/ghq/github.com/coma/memos.vim"))
vim.opt.runtimepath:append(vim.fn.expand("~/ghq/github.com/Comamoca/vimskey"))

vim.opt.runtimepath:append(vim.fn.expand("~/.ghq/github.com/Comamoca/sandbox/ex_gleam_denops"))
vim.opt.runtimepath:append(vim.fn.expand("~/.ghq/github.com/coma/vim-spotify"))

vim.opt.virtualedit = "none"

vim.cmd([[let maplocalleader = ' ']])

vim.opt.expandtab = true

vim.opt.foldmethod = "marker"

vim.opt.foldmethod = "marker"

vim.api.nvim_create_autocmd("BufEnter", {
  pattern = { "*.md", "*.markdown" },
  callback = function()
    vim.keymap.set("n", "<leader>er", "<cmd>call morg#run()<CR>")
  end,
})

vim.api.nvim_create_user_command("Init", "e $MYVIMRC", {})
vim.api.nvim_create_user_command("Scratch", function()
  require("snacks").scratch()
end, {})

----- Neovide -----

if vim.g.neovide then
  vim.g.neovide_cursor_vfx_mode = "torpedo"
  vim.o.background = "dark"
  vim.g.neovide_theme = "dark"

  local bg = "#1e1e2e"

  for _, group in ipairs({
    "Normal",
    "NormalNC",
    "NormalFloat",
    "SignColumn",
    "EndOfBuffer",
  }) do
    vim.api.nvim_set_hl(0, group, { bg = bg })
  end
end


vim.keymap.set('n', '/', function()
  local input = vim.fn.input('/')
  if input == '' then
    return ''
  end
  local pattern = vim.fn['kensaku#query'](input)
  -- 起動していないときは '' が返るので、入力をそのまま検索する
  if pattern == '' then
    pattern = input
  end
  return '/' .. pattern .. '\r'
end, { expr = true, replace_keycodes = false, desc = 'kensaku search' })
