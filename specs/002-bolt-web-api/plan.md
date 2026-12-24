# Implementation Plan: Web API on Bolt

**Branch**: `002-bolt-web-api` | **Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

Bolt replaces the standard library's HTTP server. `server/main.zig` serves files over HTTP/1.1 and
`server/api.zig` translates gRPC calls into calls of the existing engine interface, compiled natively.

## Technical Context

**Language/Version**: Zig 0.16.0

**Primary Dependencies**: [Bolt](https://github.com/dbrrt/bolt) (Apache-2.0), pinned by commit and hash
in `build.zig.zon`, chosen by the project owner. It has no dependencies of its own; the server now links
libc. The browser application does not contain it.

**Testing**: `zig build test-server`; `tests/server/` runs with the browser tests

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | The editor never calls the API; the server listens on 127.0.0.1 |
| II. Zig engine, thin shell | Pass | The server is Zig, optional, and uses the documented engine interface |
| III. WebGL with a reference | Pass | Not affected |
| IV. One command registry | Pass | `Command` runs registry commands. `Open` and `AddImage` use the same engine calls as the shell |
| V. Non-destructive, fidelity | Pass | `Open` returns the engine's warnings; malformed input is tested |
| VI. Test-first | Pass | Server tests were written first and failed against the old server |
| VII. Original work | Pass | Bolt is recorded in `THIRD_PARTY.md` |

## Decisions

- **Paged results.** Bolt closes an HTTP/2 connection when a reply exceeds the client's flow-control
  window, and sends an HTTP/3 reply as one datagram. Replies carry at most 16 KiB and 1,000 bytes, and
  `Read` returns the rest. HTTP/2 connections allow one call at a time so that windows are never exceeded.
- **Files over HTTP/1.1 only**, for the same reason. Browsers use HTTP/1.1 without TLS anyway.
- **Files are read at the start**, because Bolt sends a body after its handler has returned. Restart the
  server after a build.
- **HTTP/3 is optional** and not advertised to browsers, which could not load the application with it.
