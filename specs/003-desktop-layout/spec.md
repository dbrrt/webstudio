# Feature Specification: Desktop Layout

**Feature Branch**: `002-bolt-web-api` (continued)

**Created**: 2026-12-24

**Status**: Draft

**Input**: User description: "I would like to have an interface like Photoshop, same menus etc."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Find functions in menus (Priority: P1)

Someone used to desktop image editors finds functions in a menu bar: File, Edit, Image, Layer, Select,
View, Window and Help.

**Independent Test**: Add a layer from the Layer menu, once with the pointer and once with the keyboard.

**Acceptance Scenarios**:

1. **Given** an open menu, **When** the pointer moves to another menu's title, **Then** that menu opens.
2. **Given** an open menu, **When** the person clicks elsewhere, **Then** it closes and the image is unchanged.
3. **Given** an action that cannot run now, **When** its menu opens, **Then** the action is dimmed.

### User Story 2 - Work in a familiar arrangement (Priority: P1)

Tools are in a strip that floats over the image and can be moved, their options are in a bar above the image, documents are tabs, panels
are on the right, and a status bar shows zoom and size.

**Independent Test**: Choose a tool in the strip, collapse a panel, and swap the two colors.

## Requirements *(mandatory)*

- **FR-001**: Every action except choosing a tool MUST be in a menu, with its shortcut.
- **FR-002**: Menus MUST NOT list functions that WebStudio does not have.
- **FR-003**: Menus MUST work with the arrow keys, Home, End, Enter, Escape and first letters.
- **FR-004**: Panels MUST collapse from their header and from the Window menu.
- **FR-005**: There MUST be a main and a second color, which can be swapped and reset.
- **FR-006**: Choosing another tool MUST NOT resize the canvas.

## Success Criteria *(mandatory)*

- **SC-001**: All tests of features 001 and 002 pass.

## Assumptions

- The arrangement and the menu names are common to desktop editors. Icons, colors and wording stay
  WebStudio's own, as Principle VII requires.
- The Filter menu came with feature 004.
