return {
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      -- extend LazyVim's ensure_installed, never replace it
      vim.list_extend(opts.ensure_installed, { "terraform", "hcl" })
    end,
  },
}
