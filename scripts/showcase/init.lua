-- Neovim config for the recordings: markup.nvim from this repository and the
-- showcase TUIs in `demos/`, with nothing around them.
vim.opt.rtp:prepend(vim.env.MARKUP_REPO)
package.path = vim.env.SHOWCASE_DIR .. "/?.lua;" .. package.path
-- Tree-sitter parsers and queries for `m.code`, from the usual install
-- places, for Neovim builds that ship without them.
local data = vim.fn.stdpath("data")
for _, dir in ipairs({ data .. "/site", data .. "/lazy/nvim-treesitter/runtime" }) do
	if vim.uv.fs_stat(dir) then
		vim.opt.rtp:append(dir)
	end
end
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
