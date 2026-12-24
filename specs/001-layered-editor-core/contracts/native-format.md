# Contract: Native document format, version 1

Extension `.webstudio`. Integers are little-endian.

| Field | Content |
|-------|---------|
| Magic | `WSTUDIO1` (8 bytes) |
| Manifest length, CRC-32 | u32, u32 |
| Manifest | JSON: document fields and nodes; planes list `[tx, ty, tile id]` |
| Tile count | u32 |
| Tile records | id u32, bytes per pixel u8, encoding u8 (0 raw, 1 zlib), length u32, CRC-32 u32 of the stored bytes, then the bytes |

Readers reject unknown versions, bad checksums, missing tiles, duplicate ids, parent cycles and values
outside the limits in [data-model.md](../data-model.md).
