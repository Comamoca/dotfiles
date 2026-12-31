local opts = { silent = true }

local keymap = vim.keymap.set

keymap("n", "<C-[><C-[>", ":noh<CR>")

keymap("n", "s", "<C-w>", opts)
keymap("n", "sl", "<c-w>l", opts)
keymap("n", "sh", "<c-w>h", opts)

keymap("i", "jj", "<ESC>", opts)

keymap("i", "<C-g>", "<C-[><C-[>")

keymap("n", "<c-p>", "{", opts)
keymap("n", "<c-n>", "}", opts)

keymap("n", "<C-f>", "<cmd>close<CR>", opts)

keymap("n", "<leader>f", "<cmd>Fern . -reveal=% -drawer -toggle -width=23<CR>", opts)
keymap("n", "<leader>t", "<cmd>ToggleTerm direction=float<CR>", opts)

keymap("n", "<M-x>", "")

-- for Emacs compativirity
keymap("n", "<C-g>", "<ESC>")

-- comfortable moation
vim.g.comfortable_motion_no_default_key_mappings = 1

keymap("n", "<C-k>", "<C-u>")
keymap("n", "<C-j>", "<C-d>")

-- goda-fi keymap。セッション名は config/nvim/goda-fi/main.go の PatchLocal。
local function goda_fi_start(name)
  return function()
    vim.fn["goda_fi#start"]({ name = name })
  end
end

-- gitfiles は fileexternal。goda_fi.lua で fd に差し替えている (ddu の file_external と同じ)。
keymap("n", "<C-o>", goda_fi_start("gitfiles"), opts) -- file open
-- Note: <C-i> == <Tab> in terminal, but we only use this in normal mode
keymap("n", "<C-i>", goda_fi_start("buffers"), opts) -- buffer open

keymap("n", "<C-l>", goda_fi_start("lines"), opts)
-- goda-fi に lsp source は無いので Neovim 組み込みの code action を使う。
keymap("n", "<leader>l", vim.lsp.buf.code_action, opts)

keymap("t", "<Esc>", [[<C-\><C-n>]])

vim.api.nvim_create_autocmd("FileType", {
  pattern = "help",
  callback = function(opts)
    vim.api.nvim_buf_set_keymap(0, "n", "gd", "<C-]>", { silent = true })
  end,
})

vim.fn.getwininfo()

vim.fn.filter(vim.fn.getwininfo(), function(key, val)
  return val.quickfix
end)
