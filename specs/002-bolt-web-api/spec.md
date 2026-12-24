# Feature Specification: Web API on Bolt

**Feature Branch**: `002-bolt-web-api`

**Created**: 2026-12-24

**Status**: Draft

**Input**: User description: "Use dbrrt/bolt as web api interface with grpc and quic"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Drive the engine from a program (Priority: P1)

A developer starts the server on their machine and creates, edits, saves and exports documents from a
program in any language, through gRPC.

**Independent Test**: Create a document, add an image, undo, and export a PNG over gRPC.

**Acceptance Scenarios**:

1. **Given** a running server, **When** a client runs any registry command, **Then** it gets the new
   state, or a gRPC status with the engine's message.
2. **Given** a result larger than one reply can carry, **When** the client reads on from an offset,
   **Then** it gets every byte.
3. **Given** a certificate, **When** a client connects over QUIC, **Then** the same calls work.

### User Story 2 - Use the editor as before (Priority: P1)

A person opens the editor from the new server and notices no difference.

**Independent Test**: The browser tests of feature 001 pass unchanged.

### Edge Cases

- Another client replaces the result while one is reading it: the read fails and says so.
- A malformed message or pixels of the wrong length: refused; the session is unaffected.
- A web page from another site tries to call the API: browsers cannot reach it over HTTP/1.1.

## Requirements *(mandatory)*

- **FR-001**: The server MUST deliver the application files with the same security headers as before.
- **FR-002**: The server MUST offer the engine's commands, state, opening, saving and PNG export as gRPC.
- **FR-003**: The API MUST be available over HTTP/2, and over HTTP/3 when a certificate is given.
- **FR-004**: The server MUST listen on the local machine only.
- **FR-005**: The editor MUST NOT call the API or depend on it.
- **FR-006**: One command MUST build the project and open a preview.

## Success Criteria *(mandatory)*

- **SC-001**: A 700 × 600 image of noise, sent, saved, reopened and exported over gRPC, exports identically
  before and after.
- **SC-002**: All tests of feature 001 pass.

## Assumptions

- "Web API" means the headless use of the engine that the constitution gives as a reason for Principle
  II. The API does not replace the engine in the browser, which Principle I forbids.
- One session, shared by all clients, is enough for one person on one machine. Separate sessions,
  accounts and network access are later features.
- Live strokes, tiles and lookup tables exist for drawing on screen and are left out.
