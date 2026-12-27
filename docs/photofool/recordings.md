---
title: Recordings
description: Record a sequence of steps and play it on many files.
icon: clapperboard
---

A recording is a list of PhotoFool steps. Play it on the current document, or on many files without a browser. The results have the same pixels as in the editor.

![File, then Recordings, while a recording is in progress](/photofool/recordings.png)

## Record in PhotoFool

1. Open a document.
2. Choose **File**, then **Recordings**, then **Record steps**.
3. Make the edits.
4. Choose **Record steps** again to stop. PhotoFool reports how many steps were recorded and asks for a name.

**Play a recording** runs a saved recording on the current document. **Play a recording on files** asks for files and writes the results. **Open recordings from a file** loads a `.json` file. **Manage recordings** lists, saves, and deletes recordings.

## Play from the command line

```sh
bun web/cli.ts recordings.json --as jpeg --to small photos/*.jpg
```

| Option | What it does |
| --- | --- |
| `--recording <name>` | Which recording, when the file has several |
| `--list` | Only shows the recordings in the file |
| `--as <format>` | `png` by default; also `jpeg`, `webp`, `tiff`, `psd`, `svg`, or `webstudio` |
| `--quality <1-100>` | For JPEG and WebP; 90 without this |
| `--to <folder>` | Where the results go; this folder without this |
| `--font <file>` | A font for text, `.ttf` or `.otf`; can be given several times |
| `--replace` | Replaces results that are there already |
| `--help` | Shows the options |

The command-line player uses the same engine as the editor. Your source files stay as they are. `--replace` is needed to overwrite a result that is already there.

[How WebStudio is built](/process/) covers the rest of the toolchain.
