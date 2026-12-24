# slashtype.el

Cloud-synced `/keyword` text expander for Emacs 27.1+ (zero external dependencies).

Expand `/pr`, `/review`, `/bug`, `/todo`, or any custom `/keyword` in Emacs with `{cursor}`, `{filename}`, `{clipboard}`, `{selection}`, `{date}`, and `{time}` — synced with the same Slashtype library you use in Neovim, VS Code, Cursor, JetBrains IDEs, Sublime Text, macOS, Windows, Slack, Gmail, and browsers.

- **Website:** https://slashtype.co/emacs
- **Free offline mode:** 20 local snippets out of the box (`~/.slashtype/emacs-snippets.json`), no account required.
- **Cloud sync (optional):** Connect a scoped read-and-add Emacs key (`~/.slashtype/emacs-key`, `0600` permissions, never inside `init.el`) to sync unlimited snippets across up to 5 computers ($39 once for life) or 25 team computers ($240/year flat).
- **Zero forced keybindings:** Bind `slashtype-expand-at-point` and `slashtype-pick` to your preferred keys, or add `slashtype-capf` to `completion-at-point-functions` for Corfu/Company popups.

## Installation

### Emacs 29+ (`use-package` with `:vc`)

```elisp
(use-package slashtype
  :vc (:url "https://github.com/founden-bot/slashtype.el" :rev :newest)
  :bind (("C-c /" . slashtype-expand-at-point)
         ("C-c s" . slashtype-pick)))
```

### `straight.el`

```elisp
(use-package slashtype
  :straight (:host github :repo "founden-bot/slashtype.el")
  :bind (("C-c /" . slashtype-expand-at-point)
         ("C-c s" . slashtype-pick)))
```

### Optional `completion-at-point` (Corfu / Company)

```elisp
(add-hook 'completion-at-point-functions #'slashtype-capf)
```

## Commands

| Command | Action |
|---|---|
| `M-x slashtype-expand-at-point` | Expand `/keyword` immediately before point (copies to kill ring safely in read-only buffers) |
| `M-x slashtype-pick` | Pick and insert a snippet via `completing-read` (works with Vertico, Ivy, Helm, Consult) |
| `M-x slashtype-save` | Save a new snippet or active region locally or to cloud |
| `M-x slashtype-connect` | Connect a scoped key from https://slashtype.co/app/keys?app=emacs |
| `M-x slashtype-sync` | Pull latest snippets from your connected library |
| `M-x slashtype-disconnect` | Delete `~/.slashtype/emacs-key` and stay offline |
| `M-x slashtype-status` | Show version, mode, snippet count, and cache path |

## Testing

```bash
emacs --batch -L . --eval "(setq byte-compile-error-on-warn t)" -f batch-byte-compile slashtype.el
emacs --batch -L . -l ert -l slashtype-test.el -f ert-run-tests-batch-and-exit
```

## License

MIT
- **Obsidian (Desktop & Mobile):** [founden-bot/slashtype-obsidian](https://github.com/founden-bot/slashtype-obsidian) ([slashtype.co/obsidian](https://slashtype.co/obsidian))
- **Logseq:** [founden-bot/slashtype-logseq](https://github.com/founden-bot/slashtype-logseq) ([slashtype.co/logseq](https://slashtype.co/logseq))
- **More Slashtype plugins:** [SiYuan](https://slashtype.co/siyuan) · [Flow Launcher (Windows)](https://github.com/founden-bot/slashtype-flow-launcher) · [PopClip (Mac)](https://slashtype.co/download/Slashtype.popclipextz)
