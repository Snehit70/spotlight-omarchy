# Spotlight for Omarchy

Press Super + Space and type. It finds apps, files, clipboard entries, screenshots, books and browser pages, and it does math and unit conversions in the same box.

[![Preview of Spotlight, click for the video with sound](media/preview.webp)](media/spotlight.mp4)

[Watch the video with sound](media/spotlight.mp4)

I built this for my own setup, so a few choices are mine. Browser search reads Helium, and books come from `~/library`.

## Install

You need [Omarchy](https://omarchy.org) with its Quickshell-based shell, plus these tools:

```sh
sudo pacman -S --needed python fd ripgrep fzf libqalculate poppler wl-clipboard wtype
omarchy plugin add https://github.com/Snehit70/spotlight-omarchy.git --enable
omarchy restart shell
```

Then add the key to `~/.config/hypr/bindings.lua`:

```lua
o.rebind("SUPER + SPACE", "Spotlight", hl.dsp.global("snehit:spotlight"))
o.rebind("ALT + SPACE", "Omarchy menu", { menu = "root" })
```

The second line moves the Omarchy menu to Alt + Space. Skip it if you bind Spotlight to another key.

Spotlight fades itself in, so turn off Hyprland's own layer animation for it in `~/.config/hypr/hyprland.lua`:

```lua
hl.layer_rule({ match = { namespace = "^snehit-spotlight$" }, no_anim = true, animation = "none" })
```

## Tabs

| Tab | What it searches |
| --- | --- |
| All | Everything below, plus apps and a few actions such as screenshots and lock |
| Files | File and folder names in your home folder, with a preview. Empty search shows recent files |
| Clipboard | Omarchy's clipboard history, text and screenshots. Enter pastes |
| Books | PDF and EPUB files in `~/library` |
| Calculator | `128*37`, `5 km to miles`, `20% of 450`. Enter copies the result |
| Browser | Helium bookmarks and history |

## Keys

| Key | Does |
| --- | --- |
| Tab, Shift + Tab | Next or previous tab |
| Ctrl + 1 to 6 | Jump to a tab |
| Enter | Open, paste or copy the selected row |
| Ctrl + C | Copy the path, clipboard entry or result |
| Ctrl + Enter | Open the folder that holds the file |
| Esc | Clear the search, then close |

To open straight into one tab, bind a key to this. The modes are `all`, `files`, `clipboard`, `books`, `calc` and `web`.

```sh
omarchy-shell shell summon snehit.spotlight '{"mode":"clipboard"}'
```

## Your data

Spotlight reads your files, clipboard history and browser history on your machine, and the plugin makes no network requests. It writes a list of file paths and PDF previews to `~/.cache/snehit-spotlight`, and app launch counts to `~/.local/state/snehit-spotlight`. It opens the browser database read-only.

To keep books somewhere else, set `ROFI_BOOKS_LIBRARY`.

## Tests

```sh
node test.js
```

## Thanks

Inspired by [Raja's Spotlight setup](https://github.com/Anuraj-dev/omarchy-spotlight). Thanks man.

The photos in the video are from NASA.

## License

[MIT](LICENSE)
