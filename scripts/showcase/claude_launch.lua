-- Opens the real Claude Code CLI in a terminal, with a clean environment, in
-- `SHOWCASE_CLAUDE_CWD`: a folder Claude Code trusts. It loads this repository as a
-- plugin, from `SHOWCASE_PLUGIN_DIR`, so the skill is `/markup-nvim:build`. Nothing
-- typed into it is ever sent.
vim.o.number = false
vim.o.signcolumn = "no"
vim.fn.jobstart({
	"env",
	"-i",
	"HOME=" .. vim.env.HOME,
	"PATH=" .. vim.env.PATH,
	"LANG=en_US.UTF-8",
	"TERM=xterm-256color",
	"COLORTERM=truecolor",
	"USER=" .. vim.env.USER,
	"claude",
	"--plugin-dir",
	vim.env.SHOWCASE_PLUGIN_DIR,
	"--no-chrome",
	"--permission-mode",
	"default",
}, { term = true, cwd = vim.env.SHOWCASE_CLAUDE_CWD })
vim.cmd("startinsert")
