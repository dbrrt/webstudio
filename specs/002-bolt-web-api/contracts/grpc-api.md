# Contract: gRPC API, `webstudio.v1.Engine`

The messages are in `server/webstudio.proto`. All calls are unary. The server has one session: every
client sees the same documents, and they are gone when it stops.

## Results

Every call returns a `Result` with an `id`, the total `size` and the first part of the `data`. While you
have fewer than `size` bytes, call `Read` with the `id` and the number of bytes you have. Any other call,
from any client, replaces the result; `Read` then fails with status 10.

| Method | Result |
|--------|--------|
| `Commands` | Registry, JSON |
| `Command`, `AddImage`, `State` | State after the call, JSON |
| `Open` | `{"warnings": [...]}` |
| `Save` | Native file |
| `ExportPng` | PNG file |

JSON has the form described in [the engine interface](../../001-layered-editor-core/contracts/engine-abi.md).
PNG, JPEG and WebP files are decoded by browsers, not by the engine, so send their pixels to `AddImage`.

## Status codes

| Code | Meaning |
|------|---------|
| 3 | Malformed message, value not allowed, unknown command, or a damaged or unsupported file |
| 5 | No open document, or no such layer |
| 8 | Too large, or not enough memory |
| 9 | Not possible in the current state, such as nothing to undo |
| 10 | The result was replaced |
| 11 | The offset is past the end |
| 12 | No such method |

`grpc-message` holds the engine's message for people.

## Limits

| | HTTP/2 | HTTP/3 (QUIC) |
|-|--------|---------------|
| Encryption | None | TLS 1.3, ECDSA P-256 certificate |
| Request | 64 MiB | One datagram, so about 1,000 bytes with headers |
| Data in one reply | 16 KiB | 1,000 bytes |
| Calls at once on a connection | 1 | 1 |

At the pinned version, Bolt's HTTP/3 completes a handshake only with Bolt's own client. curl, quic-go and
aioquic fail: it requires connection IDs of exactly 8 bytes, among other differences. Use HTTP/2 until that
is fixed. Lost HTTP/3 packets are not sent again.
