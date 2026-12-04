-- Neovim config for the recordings: markup.nvim from this repository and the
-- showcase TUIs in `demos/`, with nothing around them.
vim.opt.rtp:prepend(vim.env.MARKUP_REPO)
package.path = vim.env.SHOWCASE_DIR .. "/?.lua;" .. package.path
vim.o.termguicolors = true
vim.o.laststatus = 0
vim.o.cmdheight = 0
vim.o.ruler = false
vim.o.showmode = false
vim.o.shortmess = vim.o.shortmess .. "IF"
vim.o.number = true
vim.o.signcolumn = "yes"
vim.o.fillchars = "eob: "
require("markup")
