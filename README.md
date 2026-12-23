# Iris

Iris is a keyboard-driven PDF and EPUB reader for macOS. The title bar and window controls stay out of the way while you read.

Press **⌘R** in a PDF to read one screen at a time. Iris centers the text even when margins alternate between pages and looks for gaps between lines to split each page. It renders the original page artwork, so equations, diagrams, and typography stay intact. Only the current screen and its two neighbors are cached at Retina resolution.

- Turn pages instantly with **Space** and **Shift+Space**. Iris remembers your place in each book.
- Press **/** to search, **↑** or **↓** to cycle through matches, and **Return** to jump to a passage.
- Open the file drawer with **⌘[**, the table of contents with **⌘]**, or the command palette and recent books with **⌘K**.
- Select text to copy it automatically, including in centered PDF mode.

## Build and run

On macOS with the Xcode Command Line Tools installed, run

```sh
make app && make install
open /Applications/Iris.app
```

The first build downloads [foliate-js](https://github.com/johnfactotum/foliate-js) for EPUB support. Books are rendered locally.
