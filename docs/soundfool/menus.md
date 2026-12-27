---
title: Menus
description: Every SoundFool menu command, and what it does.
icon: menu
---

SoundFool menus are Session, Edit, and View. The same Arrange and Mix views also sit as tabs on the top bar. Undo and Redo sit on the top bar as well.

![The Session menu](/soundfool/menu-session.png)

## Session

| Command | What it does |
| --- | --- |
| New session | Starts an empty session named Untitled |
| Open the demo song | Loads tracks named Drums, Hats, Bass, and Keys |
| Import audio | Reads a WAV file and places it on an audio track at the playhead. Adds an audio track if the session has none. |
| Save session | Downloads a `.soundfool` file that holds the session and its WAV sources |
| Bounce mix | Writes a stereo WAV of the mix, named after the session |

The current page does not list Open session. Keep the downloaded `.soundfool` file and the bounced WAV.

[Session and files](/soundfool/session) · [Play, record, and bounce](/soundfool/bounce)

## Edit

![The Edit menu, with Split at playhead and Delete clip](/soundfool/menu-edit.png)

| Command | What it does |
| --- | --- |
| Undo | Takes back the last session edit |
| Redo | Restores the last undone edit |
| Split at playhead | Cuts the selected clip in two at the playhead. Needs a selected clip. |
| Delete clip | Removes the selected clip. Needs a selected clip. |

[Arrange](/soundfool/arrange)

## View

![The View menu, with Arrange, Mix, and zoom](/soundfool/menu-view.png)

| Command | What it does |
| --- | --- |
| Arrange | Shows track headers beside the timeline |
| Mix | Shows one channel strip per track |
| Zoom in | Makes a second wider on the timeline |
| Zoom out | Makes a second narrower on the timeline |

[Mix](/soundfool/mix)

## Commands outside the menus

These sit on the page, not in a menu. They are part of the same session.

| Control | Where | What it does |
| --- | --- | --- |
| Import audio | Top bar and Files | Same as Session › Import audio |
| Bounce mix | Top bar | Same as Session › Bounce mix |
| Add audio track | Files | Starts an empty audio track named Audio |
| Add instrument track | Files | Starts an empty instrument track named Instrument |
| Mute, Solo, Arm | Track header and Mix | Silences a track, plays only soloed tracks, or marks a track |
| Volume, Balance | Track header and Mix | Sets level in decibels and left-right balance |
| Insert | Properties and Mix | Chooses Gain, Tone, Squeeze, Echo, Room, or None |
| Play, Stop, Return | Transport | Plays from the playhead, stops, or returns to the start |
| Record | Transport | Records a microphone take as `Take.wav` |
| Space | Keyboard | Toggles play and stop, unless a text field has the focus |
