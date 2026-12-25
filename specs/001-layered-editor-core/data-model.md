# Data Model: Layered Editor Core

- **Document**: width and height (1–16384, product at most 100 000 000), ordered nodes, active node,
  optional selection.
- **Node**: id (unique, never reused in a document), parent id (0 is the root), kind (`pixel`, `group`,
  `adjustment`), name (at most 255 bytes), visible, locked, opacity (0–1), blend mode, offset, pixels
  (pixel nodes only), optional mask, mask enabled, adjustment settings (adjustment nodes only).
  Pixel nodes can also have a source (a shape or text and a matrix) that their pixels are drawn from, and
  a style (shadow, glow, outline, color overlay). Nodes with a source cannot be painted on.
  A node can be clipped to the nearest sibling below that is not clipped; see feature 008.
  Siblings are ordered bottom to top by their position in the list. A group cannot contain itself.
- **Plane**: sparse tiles of 1 or 4 bytes per pixel, with a fill value for absent tiles.
- **Tile**: 256 × 256 pixels, reference count, generation number. Shared tiles are never modified.
- **Selection**: a 1-byte plane in document coordinates. Absent means everything is selected.
- **History**: up to 101 snapshots and a position. A new change discards the redo side. The oldest
  entries are dropped when unique tile memory passes the limit.
- **Stroke**: begins on one node, accumulates coverage, then ends as one history entry or is cancelled.
