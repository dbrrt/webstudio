---
title: Menus
description: Every PhotoFool menu command, and what it does.
icon: menu
---

PhotoFool menus are File, Edit, Image, Layer, Select, Filter, View, Window, and Help. A command that opens a form ends with an ellipsis in the menu. **Find an action** (`Ctrl+K` or `⌘K`) finds the same commands by name.

A command stays unavailable until its needs are met: a document, a layer, a selection, a mask, or an earlier step to undo. Ctrl is Command on a Mac.

![The File menu, with Recordings](/photofool/menu-file.png)

## File

| Command | Keys | What it does |
| --- | --- | --- |
| New document | `Shift+N` | Asks for a name, width, height, and a white, current-colour, or transparent background. Default size 1600 × 1200. |
| Open files | `Ctrl+O` or `⌘O` | Opens pictures, PSD, PSB, WebStudio files, or a `.cube` lookup table. |
| Close document | | Closes the current document. Asks before unsaved changes are lost. |
| Save document | `Ctrl+S` or `⌘S` | Writes a `.webstudio` file that keeps the layers. |
| Export image | `Ctrl+E` or `⌘E` | Writes PNG, JPEG, WebP, AVIF, GIF, TIFF, or PSD. [Export](/photofool/export) |
| Add image as layer | | Places another picture on the current document. |
| Recordings › Record steps | | Starts recording. Choose it again to stop, then keep or delete the steps. |
| Recordings › Play a recording | | Plays a saved recording on the current document. |
| Recordings › Play a recording on files | | Plays a recording on chosen files and downloads PNG, JPEG, or WebP results. |
| Recordings › Open recordings from a file | | Loads recordings from a `.json` file. |
| Recordings › Manage recordings | | Saves a recording as a file, or deletes it. |

[File formats](/photofool/files) · [Recordings](/photofool/recordings)

## Edit

![The Edit menu](/photofool/menu-edit.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Undo | `Ctrl+Z` or `⌘Z` | Takes back the last change. Cancels a change that is still being made. |
| Redo | `Ctrl+Shift+Z` or `⌘⇧Z` | Restores the last undone change. |
| Clear undo history | | Frees memory. The picture stays as it is. Earlier changes can no longer be undone. |
| Cut | `Ctrl+X` or `⌘X` | Copies the active layer, mask, or selection and clears it. |
| Copy | `Ctrl+C` or `⌘C` | Copies the active layer, mask, or selection. |
| Copy merged | `Ctrl+Shift+C` or `⌘⇧C` | Copies the visible image, or the selected part of it, across all layers. |
| Paste | `Ctrl+V` or `⌘V` | Pastes the clipboard as a new layer, into the active mask or selection when editing one, or as a new document when none is open. |
| Paste into selection | `Ctrl+Shift+V` or `⌘⇧V` | Pastes the clipboard as a new layer centered in the active selection, clipped with a layer mask from the selection. |
| Fill with the current color | `Shift+F` | Fills the layer or the selection with the main colour. |
| Fill with the second color | | Fills with the second colour. |
| Fill with the current pattern | | Fills a pixel layer with the current pattern. |
| Gradient over the layer | | Asks for direction, colours, and whether the end is transparent. |
| Clear pixels | `Delete` | Empties the layer or the selection. |
| Transform › Scale and rotate layer | `Ctrl+T` or `⌘T` | Asks for width, height, and rotation. |
| Transform › Transform layer with handles | | Chooses the Transform tool. |
| Transform › Distort layer by numbers | | Sets where the four corners go. |
| Transform › Bend layer | | Bends the layer into Arc, Wave, Bulge, or Rise to the right. |
| Transform › Content-aware scale | | Changes the size and keeps a selected area's shape. |
| Transform › Flip layer left to right | | Mirrors the layer. |
| Transform › Flip layer top to bottom | | Mirrors the layer. |
| Brushes › Save brush | | Saves the current brush under a name. |
| Brushes › Manage brushes | | Saves brushes as a `.json` file, or deletes them. |
| Brushes › Open brushes from a file | | Loads brushes from a `.json` file. |
| Brushes › Make a brush tip from the selection | | Makes a tip from the selected pixels. |
| Brushes › Delete the brush tip in use | | Deletes the current tip. A round tip cannot be deleted. |
| Brushes › Make a pattern from the selection | | Makes a pattern from the selection. |
| Brushes › Delete the pattern in use | | Deletes the current pattern. |
| Brushes › Reset the brush | | Restores the starting brush. |
| Swatches › Add the main color to the swatches | | Adds the main colour to Swatches. |
| Swatches › Remove a swatch | | Removes one swatch. |
| Swatches › Reset the swatches | | Restores the starting swatches. |
| Swatches › Open swatches from a file | | Loads a `.gpl` palette. |
| Swatches › Save the swatches as a file | | Writes `swatches.gpl`. |
| Set where to copy from | | Asks for the pixel that Clone and Heal copy from. |
| Add a font | | Loads a `.ttf` or `.otf` file for text. |
| Swap colors | `X` | Exchanges the main and second colours. |
| Reset colors to black and white | `D` | Sets black as the main colour and white as the second colour. |
| Change shortcuts | | Edits the keys of every action. |
| Shortcuts without Ctrl or Command | | Lets letter keys run tools while you type. |

[Paint and retouch](/photofool/paint) · [Transform, crop, and size](/photofool/transform) · [Keyboard shortcuts](/photofool/shortcuts)

## Image

![The Image menu](/photofool/menu-image.png)

**Image › Adjustments** writes the change into the current pixels. The same names under **Layer › New adjustment layer** add a layer that stays editable.

| Command | What it does |
| --- | --- |
| Adjustments › Levels | Black point, white point, gamma, and output range |
| Adjustments › Curves | A curve of input against output |
| Adjustments › Hue and saturation | Hue, saturation, and lightness |
| Adjustments › Brightness and contrast | Brightness and contrast |
| Adjustments › Exposure | Stops, offset, and gamma |
| Adjustments › Warmth and tint | Warmth and tint |
| Adjustments › Vibrance | Vibrance and saturation |
| Adjustments › Photo filter | A colour filter, with density |
| Adjustments › Channel mixer | How much of each channel goes into red, green, and blue |
| Adjustments › Color balance | Shadows, midtones, and highlights |
| Adjustments › Black and white | How red, green, and blue become gray |
| Adjustments › Invert | Inverts the tones |
| Adjustments › Posterize | Reduces the number of tones |
| Adjustments › Threshold | Turns the picture into black and white at a level |
| Adjustments › Gradient map | Maps tones onto a gradient |
| Adjustments › Color lookup table | Applies a `.cube` file |
| Automatic levels | Adds an adjustment from the current picture |
| Automatic contrast | Adds an adjustment from the current picture |
| Automatic color | Adds an adjustment from the current picture |
| Match colors of another layer | Copies the colour of one pixel layer onto another |
| Image size | Resizes the picture. Keep proportions is on by default. |
| Canvas size | Adds or removes room around the picture |
| Crop to selection | Cuts the canvas to the selection |
| Color depth › 8 bits per channel | Sets 8 bits per channel |
| Color depth › 16 bits per channel | Sets 16 bits per channel |
| Slices › Slice from the selection | Names a slice from the selection |
| Slices › Slices between the guides | Cuts the canvas on the guides |
| Slices › Change or remove a slice | Edits the name or deletes one slice |
| Slices › Remove all slices | Clears every slice |
| Turn image › Turn image to the right | Rotates the whole document 90 degrees |
| Turn image › Turn image to the left | Rotates the whole document the other way |
| Turn image › Turn image upside down | Rotates the whole document 180 degrees |
| Turn image › Flip image left to right | Mirrors the whole document |
| Turn image › Flip image top to bottom | Mirrors the whole document |

[Adjustments](/photofool/adjust) · [Transform, crop, and size](/photofool/transform)

## Layer

![The Layer menu](/photofool/menu-layer.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Add layer | `Shift+L` | Adds an empty pixel layer |
| New adjustment layer › … | | Adds Levels, Curves, and the other adjustments as layers |
| New fill layer › Color | | Adds a colour fill that covers the canvas |
| New fill layer › Gradient | | Adds a gradient fill |
| New fill layer › Pattern | | Adds a pattern fill. Make a pattern first. |
| Add text | | Places a text layer |
| Text › Turn into shape | | Converts letters to outlines |
| Duplicate layer | `Ctrl+J` or `⌘J` | Copies the current layer |
| Copy selection to new layer | | Lifts the selected pixels onto a new layer |
| Cut selection to new layer | | Cuts the selected pixels onto a new layer |
| Delete layer | `Shift+Delete` | Deletes the chosen layers |
| Rename layer | `F2` | Changes the name |
| Show or hide layer | | Hides or shows the layer |
| Layer style › Shadow | | Adds or removes a shadow |
| Layer style › Glow | | Adds or removes a glow |
| Layer style › Outline | | Adds or removes an outline |
| Layer style › Color overlay | | Adds or removes a colour overlay |
| Layer style › Inner shadow | | Adds or removes an inner shadow |
| Layer style › Inner glow | | Adds or removes an inner glow |
| Layer style › Bevel | | Adds or removes a bevel |
| Layer style › Gradient overlay | | Adds or removes a gradient overlay |
| Layer style › Pattern overlay | | Adds or removes a pattern overlay |
| Layer style › Copy layer style | | Copies the style of the current layer |
| Layer style › Paste layer style | | Pastes a copied style onto the chosen layers |
| Layer style › Remove layer style | | Clears the style |
| Layer style › Save layer style | | Saves the style under a name |
| Layer style › Use a saved style | | Applies a saved style |
| Layer style › Manage saved styles | | Saves styles as a `.json` file, or deletes them |
| Layer style › Open styles from a file | | Loads styles from a `.json` file |
| Mask › Add mask | | Adds a mask that hides part of the layer |
| Mask › Delete mask | | Removes the mask |
| Mask › Turn mask on or off | | Shows the layer as it is, or with the mask |
| Mask › Paint on mask or on layer | | Switches the brush between the mask and the pixels |
| Clip to layer below | `Ctrl+Shift+G` or `⌘⇧G` | Shows the layer only where the layer below has pixels |
| Turn shape, text or fill into pixels | | Rasterizes a generated layer |
| Group layers | `Ctrl+G` or `⌘G` | Puts the chosen layers in a group |
| Move layer out of its group | | Lifts the layer out of its group |
| Arrange › Move layer up | `Shift+↑` | Moves the layer toward the top |
| Arrange › Move layer down | `Shift+↓` | Moves the layer toward the bottom |
| Arrange › Move layer by an exact distance | | Asks for pixels right and down |
| Align › Align left edges | | Lines up left edges |
| Align › Align centers across | | Lines up centres across |
| Align › Align right edges | | Lines up right edges |
| Align › Align top edges | | Lines up top edges |
| Align › Align centers down | | Lines up centres down |
| Align › Align bottom edges | | Lines up bottom edges |
| Align › Even gaps across | | Evens horizontal gaps. Needs at least three layers. |
| Align › Even gaps down | | Evens vertical gaps. Needs at least three layers. |
| Lock › Lock or unlock layer | | Locks or unlocks the whole layer |
| Lock › Lock transparency of layer | | Keeps transparent pixels as they are |
| Lock › Lock pixels of layer | | Keeps the pixels as they are |
| Lock › Lock position of layer | | Keeps the layer where it is |
| Choose and link › Choose all layers | | Chooses every layer |
| Choose and link › Choose only the current layer | | Clears the extra choice |
| Choose and link › Link layers, so that they move together | | Links the chosen layers. Needs at least two. |
| Choose and link › Unlink layers | | Unlinks the chosen layers |
| Choose and link › Color label of layer | | Sets none, red, orange, yellow, green, blue, violet, or gray |
| Choose and link › Frame time of layer | | Sets how long the layer shows in a GIF. 0 shows it in every frame. |
| Versions › Save version of the layers | | Keeps which layers show, where they are, and how they are blended and styled |
| Versions › Switch to or delete a version | | Brings a version back, or deletes it |
| Merge with layer below | `Ctrl+Shift+E` or `⌘⇧E` | Joins the layer with the one below |
| Merge group, mask and effects | | Turns a group, a mask, or styles into pixels |
| Add merged copy of everything | | Adds one pixel layer of the whole picture |
| Flatten image | | Joins every layer into one |

Align uses the selection if there is one, otherwise the chosen layers, otherwise the canvas. Hidden layers are named before a merge deletes them.

[Layers, masks, and styles](/photofool/layers)

## Select

![The Select menu](/photofool/menu-select.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Select all | `Ctrl+A` or `⌘A` | Selects the canvas |
| Select an area by numbers | | Asks for a box or an oval |
| Clear selection | `Ctrl+D` or `⌘D` | Removes the selection |
| Invert selection | `Ctrl+I` or `⌘I` | Swaps what is selected |
| Select the subject | | Finds the main subject |
| Select a hue | | Starts with the hue of the main colour. Grays are left out. |
| Select by lightness | | From 0 for black to 100 for white |
| Select the shape of the layer | | Uses the layer's opaque pixels |
| Select what the mask shows | | Uses the mask |
| Grow selection | | Moves the border outward |
| Shrink selection | | Moves the border inward |
| Select a band along the edge | | Keeps a band of a given width |
| Feather selection | | Softens the edge |
| Smooth selection | | Removes specks and rounds corners |
| Refine edge of selection | | Finds hair and other soft edges by colour |
| Move selection by an exact distance | | Moves the outline without moving the pixels |
| Scale and rotate selection | | Changes the outline without moving the pixels |
| Paint on the selection | | Lets a brush edit the selection itself |
| Save selection | | Keeps a named selection in the document |
| Load or delete a saved selection | | Brings a saved selection back, combines it, or deletes it |

[Selections](/photofool/select)

## Filter

![The Filter menu](/photofool/menu-filter.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Repeat the last filter | `Ctrl+Shift+F` or `⌘⇧F` | Runs the last filter again |
| Keep new filters editable | | Leaves a new filter on the layer |
| Blur › Gaussian blur | | Softens by a radius |
| Blur › Motion blur | | Softens along a distance and angle |
| Blur › Box blur | | Softens with a box |
| Blur › Surface blur | | Softens and keeps strong edges |
| Blur › Radial blur | | Turns or zooms from a centre |
| Blur › Lens blur | | Softens with bright spots |
| Noise › Add noise | | Adds noise |
| Noise › Reduce noise | | Reduces lightness and colour noise |
| Noise › Reduce specks | | Removes small specks |
| Stylize › Emboss | | Lights the picture from an angle |
| Stylize › Find edges | | Keeps the edges |
| Stylize › Drawn edges | | Draws dark lines |
| Stylize › Oil paint | | Groups tones |
| Stylize › Pixelate | | Makes blocks |
| Stylize › Halftone | | Makes dots |
| Stylize › Dither | | Reduces colours with a pattern or with noise |
| Distort › Twirl | | Twirls around the middle |
| Distort › Pinch | | Pinches inward, or outward below 0 |
| Distort › Spherize | | Bulges, or hollows below 0 |
| Distort › Waves | | Makes waves |
| Distort › Ripples | | Makes ripples |
| Distort › Polar coordinates | | Bends into a circle, or unrolls a circle |
| Distort › Lens correction | | Bends lines and darkens corners |
| Distort › Offset | | Moves pixels right and down |
| Sharpen › Sharpen | | Sharpens, with presets for Screens, Print, Portraits, and Soft photos |
| Sharpen › Smart sharpen | | Sharpens and limits the halo |
| Sharpen › High pass | | Keeps fine detail |
| Clouds and noise | | Makes Clouds, Ridges, or Grain |
| Shadows and highlights | | Brightens shadows and darkens highlights |
| Own kernel | | Applies 5 rows of 5 weights |
| Apply filters to the pixels | | Writes kept filters into the pixels |
| Filter mask › Add filter mask | | Limits a kept filter to part of the layer |
| Filter mask › Delete filter mask | | Removes the filter mask |
| Filter mask › Paint on filter mask or on layer | | Switches the brush between the filter mask and the pixels |

[Filters](/photofool/filters)

## View

![The View menu](/photofool/menu-view.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Zoom in | `+` | Zooms in |
| Zoom out | `-` | Zooms out |
| Fit to window | `0` | Fits the canvas in the window |
| Zoom to 100% | `1` | Shows one document pixel per screen pixel |
| Turn view › Turn the view to the right | | Turns the canvas 15 degrees |
| Turn view › Turn the view to the left | | Turns the canvas 15 degrees the other way |
| Turn view › Turn the view back | | Restores the usual orientation |
| Rulers | `Shift+R` | Shows or hides rulers |
| Guides | `Shift+G` | Shows or hides guides |
| Grid | | Shows or hides the grid |
| Snap to guides, grid and edges | `Shift+S` | Snaps moves and draws |
| Add a guide | | Places a guide by numbers |
| Move or remove a guide | | Changes one guide |
| Remove all guides | | Clears every guide |
| Size of the grid | | Sets the distance between lines |
| Appearance › Like the system | | Follows the system look |
| Appearance › Dark | | Stays dark |
| Appearance › Light | | Stays light |
| Language › Like the browser | | Follows the browser language |
| Language › English | | Uses English the next time the editor opens |
| Language › Deutsch | | Uses Deutsch the next time the editor opens |

[View, panels, and shortcuts](/photofool/view)

## Window

![The Window menu](/photofool/menu-window.png)

| Command | What it does |
| --- | --- |
| Navigator panel | Shows or hides Navigator |
| Info panel | Shows or hides Info |
| History panel | Shows or hides History |
| Color panel | Shows or hides Color |
| Swatches panel | Shows or hides Swatches |
| Brush panel | Shows or hides Brush |
| Histogram panel | Shows or hides Histogram |
| Properties panel | Shows or hides Properties |
| Layers panel | Shows or hides Layers |

## Help

![The Help menu](/photofool/menu-help.png)

| Command | Keys | What it does |
| --- | --- | --- |
| Find an action | `Ctrl+K` or `⌘K` | Finds every action by name and shows its keys |
| Open the documentation | | Opens these pages |
