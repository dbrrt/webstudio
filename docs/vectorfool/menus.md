---
title: Menus
description: Every VectorFool menu command, and what it does.
icon: menu
---

VectorFool menus are File, Edit, Object, View, and Help. A command that opens a form ends with an ellipsis in the menu. **Find an action** (`Ctrl+K` or `⌘K`) finds the same commands by name.

A command stays unavailable until its needs are met: a document, a layer, a shape, or text. Ctrl is Command on a Mac.

![The Object menu](/vectorfool/menu-object.png)

## File

![The File menu](/vectorfool/menu-file.png)

| Command | Keys | What it does |
| --- | --- | --- |
| New document | `Shift+N` | Starts another artboard. Asks for a name, size, and background. |
| Open files | `Ctrl+O` or `⌘O` | Opens SVG first, then pictures, PSD, PSB, and WebStudio files. |
| Close document | | Closes the current drawing. Asks before unsaved changes are lost. |
| Save document | `Ctrl+S` or `⌘S` | Writes a `.webstudio` file that keeps the objects. |
| Export image | `Ctrl+E` or `⌘E` | Writes SVG or PNG. [Export](/vectorfool/export) |
| Add image as layer | | Places a picture on the artboard. |

[File formats](/vectorfool/files)

## Edit

![The Edit menu](/vectorfool/menu-edit.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Undo | `Ctrl+Z` or `⌘Z` | Takes back the last change |
| Redo | `Ctrl+Shift+Z` or `⌘⇧Z` | Restores the last undone change |
| Clear undo history | | Frees memory. The drawing stays as it is. Earlier changes can no longer be undone. |
| Cut | `Ctrl+X` or `⌘X` | Copies the chosen objects and removes them from the artboard |
| Copy | `Ctrl+C` or `⌘C` | Copies the chosen objects, keeping shapes, paths, text, groups, styles, and masks editable |
| Paste | `Ctrl+V` or `⌘V` | Pastes the copied objects into the current drawing, or pastes an image from the clipboard |
| Swap colors | `X` | Exchanges the fill and outline colours |
| Reset colors to black and white | `D` | Restores the starting colours |
| Swatches › Add the main color to the swatches | | Adds the main colour to Swatches |
| Swatches › Remove a swatch | | Removes one swatch |
| Swatches › Reset the swatches | | Restores the starting swatches |
| Swatches › Open swatches from a file | | Loads a `.gpl` palette |
| Swatches › Save the swatches as a file | | Writes `swatches.gpl` |

## Object

| Command | Keys | What it does |
| --- | --- | --- |
| Add text | | Places a text layer |
| Add shape by numbers | | Places a rectangle, ellipse, line, polygon, star, or arrow at an exact size |
| Text › Put on path | | Runs the chosen text along the chosen shape |
| Text › Turn into shape | | Converts letters to outlines |
| Shapes › Join | | Makes one shape from two or more shape layers |
| Shapes › Cut out | | Cuts the upper shapes out of the lowest |
| Shapes › Overlap only | | Keeps where the shapes overlap |
| Shapes › Without the overlap | | Keeps where the shapes do not overlap |
| Shapes › Turn into path | | Converts a rectangle, ellipse, polygon, star, or line into anchors |
| Add layer | `Shift+L` | Adds an empty layer |
| Duplicate layer | `Ctrl+J` or `⌘J` | Copies the current object |
| Delete layer | `Shift+Delete` | Deletes the chosen objects |
| Rename layer | `F2` | Changes the name |
| Show or hide layer | | Hides or shows the object |
| Group layers | `Ctrl+G` or `⌘G` | Puts the chosen objects in a group |
| Move layer out of its group | | Lifts an object out of its group |
| Move layer up | `Shift+↑` | Moves the object toward the top |
| Move layer down | `Shift+↓` | Moves the object toward the bottom |

Put on path needs a text layer and a shape layer. Combine needs two or more shape layers. Ctrl-click or Shift-click in the Layers panel adds a layer to the choice.

[Shapes](/vectorfool/shapes) · [Type](/vectorfool/type) · [Draw paths](/vectorfool/paths) · [Objects, files, and view](/vectorfool/objects)

## View

![The View menu](/vectorfool/menu-view.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Zoom in | `+` | Zooms in |
| Zoom out | `-` | Zooms out |
| Fit to window | `0` | Fits the artboard in the window |
| Zoom to 100% | `1` | Shows one document pixel per screen pixel |
| Appearance › Like the system | | Follows the system look |
| Appearance › Dark | | Stays dark |
| Appearance › Light | | Stays light |
| Language › Like the browser | | Follows the browser language |
| Language › English | | Uses English the next time the editor opens |
| Language › Deutsch | | Uses Deutsch the next time the editor opens |

## Help

![The Help menu](/vectorfool/menu-help.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Find an action | `Ctrl+K` or `⌘K` | Finds every action by name and shows its keys |
| Open the documentation | | Opens these pages |
