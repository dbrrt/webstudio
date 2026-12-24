# Contract: Engine ABI, version 2

The module exports `memory` and has no imports. Pointers are byte offsets. Text is UTF-8. A status of
0 is success; otherwise the result buffer holds `{"error": code, "message": text}`. The result buffer
is valid until the next call. Memory may grow in any call, so views must be recreated.

| Export | Purpose |
|--------|---------|
| `ws_abi_version() u32` | Must equal 2 |
| `ws_alloc(len) ptr`, `ws_free(ptr, len)` | Input buffers; `ws_alloc` returns 0 on failure |
| `ws_result_ptr()`, `ws_result_len()` | Result of the previous call |
| `ws_command(ptr, len)` | Runs `{"name", "params", "coalesce"?}` |
| `ws_commands()` | Registry as JSON |
| `ws_state()` | Documents, layers, history and selection as JSON |
| `ws_probe(ptr, len)` | Detects format and dimensions, and enforces size limits |
| `ws_add_image(ptr, w, h, name, name_len, as_document)` | Adds RGBA8 pixels |
| `ws_open(ptr, len, name, name_len)` | Opens a native or PSD file; result lists warnings |
| `ws_save(encoding)` | Native file: 0 compressed, 1 raw tiles, 2 only the part before the tile count |
| `ws_export_png(scale)` | Flattened PNG in one call, for the server |
| `ws_job_start(kind, scale, fill)` | Starts an export or save of the document as it is now; kind 0 PNG, 1 RGBA8, 2 native file, 3 PSD; `fill` is 0xRRGGBB behind transparency, or -1. Exports use slot 0 and saves slot 1; a new job replaces the one in its slot |
| `ws_job_step(slot)` | 0 finished, with the file as result; 1 error; 2 call again |
| `ws_job_progress(slot)`, `ws_job_cancel(slot)` | Part done, 0 to 1; ends a job |
| `ws_add_font(ptr, len)` | Makes a TrueType font available to text; returns its name |
| `ws_composite(x, y, w, h)` | Reference pixels as RGBA8 |
| `ws_tiles(node, plane)` | `[tx, ty, generation, ptr]` as i32; plane 0 pixels, 1 mask, 2 selection, 3 effects behind the pixels, 4 pixels with their color overlay |
| `ws_coarse(node, plane, level, x, y)` | One 256 × 256 tile averaged from 2^level × 2^level tiles, level 1 to 4; color is premultiplied |
| `ws_lut(node)` | 768 bytes: red, green and blue tables of an adjustment |
| `ws_stroke_begin(ptr, len)`, `ws_stroke_point(x, y, pressure)`, `ws_stroke_end(commit)` | Live strokes |

Commands with the same non-empty `coalesce` value, run in succession, share one history entry.
