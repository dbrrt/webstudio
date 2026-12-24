# Accessibility review against WCAG 2.2 AA

`tests/browser/access.test.ts` checks these on every run, with a document, dialogs and menus open:

- every control has a name, and nothing is smaller than 24 × 24 px (2.5.8);
- text has a contrast of 4.5:1 and the edges of fields 3:1 (1.4.3, 1.4.11);
- the tools are one tab stop, and arrow keys move inside them; their grip is another (2.4.3);
- the floating tools also move with the arrow keys and from the Window menu (2.5.7, 2.1.1);
- shortcuts without Ctrl or Command can be turned off in the Edit menu (2.1.4);
- errors stay until they are dismissed (2.2.1);
- selecting, cropping and moving also work by numbers (2.5.7, 2.1.1).

Shapes, gradients, text and the clone source can also be set with a form or panel. Painting with a brush
follows the path of the pointer, which 2.1.1 exempts.

## Needs a person

- Screen reader use: reading order, and whether notices and progress are helpful.
- Zoom to 400% and text spacing (1.4.10, 1.4.12).
