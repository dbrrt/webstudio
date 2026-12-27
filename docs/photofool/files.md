---
title: File formats
description: What PhotoFool opens, saves, and exports, and what each kind of file keeps.
icon: folder-open
---

**Open files** (`Ctrl+O` or `⌘O`) lists the kinds below. The Format menu shows the full list first, then one entry per kind. Drop a file on the page to open it the same way. **Add image as layer** places another picture on the current document.

**Save document** (`Ctrl+S` or `⌘S`) writes a `.webstudio` file named after the document. **Export** (`Ctrl+E` or `⌘E`) writes a picture or a layered PSD.

![The New document form, with name, size, and background](/photofool/new.png)

## Layered documents

These keep layers.

| Format | Extension | Open | Save | Export |
| --- | --- | --- | --- | --- |
| WebStudio | `.webstudio` | Yes | Yes | No |
| PSD | `.psd` | Yes | No | Yes |
| PSB | `.psb` | Yes | No | No |

A `.webstudio` file is the native document. It keeps layers, masks, adjustments, filters, styles, selections that were saved, guides, and slices. PhotoFool and VectorFool both open it.

PhotoFool opens layered PSD and PSB files. When a file uses something PhotoFool cannot match, it says what it left out or changed. Examples: a blend mode it does not have becomes Normal; CMYK or Lab colours become RGB; 32 bits per channel open as 16 bits, and values brighter than white become white; a missing font keeps the look of the text until you change it.

PSD export writes layers. Text, shapes, and fills become pixels. Layer styles become pixels, with shadows, glows, and outlines in a layer of their own. Colour lookup tables are left out of the layers; only the flattened image in the file shows them. Some adjustments can look a little different in other programs. PhotoFool lists those losses before the export writes the file.

## Flat images

These hold one image. Opening one starts a document with a single pixel layer.

| Format | Extension | Open | Export |
| --- | --- | --- | --- |
| PNG | `.png` | Yes | Yes |
| JPEG | `.jpg`, `.jpeg` | Yes | Yes |
| WebP | `.webp` | Yes | Yes |
| AVIF | `.avif` | Yes | Yes, when the browser can write it |
| GIF | `.gif` | Yes | Yes |
| TIFF | `.tif`, `.tiff` | Yes | Yes |

JPEG has no transparency. Export can fill transparent areas with a colour. PNG, TIFF, and PSD can keep 16 bits per channel. JPEG, WebP, AVIF, and GIF cannot. GIF export can write animation from layers that have a frame time.

PhotoFool does not open camera raw files such as DNG, CR2, NEF, or ARW.

## Other files

| Kind | Extension | What PhotoFool does |
| --- | --- | --- |
| Colour lookup table | `.cube` | Opens as a Color lookup table adjustment |
| Font | `.ttf`, `.otf` | **Add a font** loads it for text layers |
| Swatches | `.gpl` | **Open swatches from a file** and **Save the swatches as a file** |
| Brushes | `.json` | **Open brushes from a file** |
| Layer styles | `.json` | **Open styles from a file** |
| Recordings | `.json` | **Open recordings from a file** |

## Documents, tabs, and recovery

**New document** asks for a name, a size from 1 to 16384 pixels, and a background. **Close document** asks before unsaved changes are lost. Several documents can stay open as tabs. Drag a tab to change the order.

PhotoFool keeps recovery copies in IndexedDB in this browser. After a reload, **Recover unsaved work?** can open those copies or delete them. Recovery copies stay in this browser for PhotoFool alone.

## Size limits

A side can be at most 16384 pixels. The whole document can be at most 100 megapixels. A file that is damaged or incomplete fails with an error. PhotoFool does not open it as a blank canvas.
