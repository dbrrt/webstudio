---
title: Session and files
description: Start a session, import WAV files, and save the work.
icon: folder-open
---

**Session**, then **New session**, starts empty. **Open the demo song** loads tracks named Drums, Hats, Bass, and Keys. **Import audio** reads a WAV file and places it on an audio track at the playhead. If the session has no audio track, SoundFool adds one named after the file.

![The Files panel listing Kick, Hat, and Bass](/soundfool/arrange.png)

![A Kick clip selected, with Split, Delete, and the track inserts](/soundfool/clip.png)

## Files panel

The Files panel lists every imported or recorded file, with mono or stereo and the duration. Click a file to place it on an audio track at the playhead. The plus beside Files imports another WAV.

The Tracks list adds an audio track or an instrument track. An audio track is named Audio. An instrument track is named Instrument.

## Save

**Save session** downloads a `.soundfool` file named after the session. That file holds the session and its WAV sources as base64. The current page does not list Open session, so keep the downloaded file and the bounced WAV.

## Undo

**Undo** and **Redo** step through session edits. They sit in the Edit menu and on the top bar.

## Menus

[Menus](/soundfool/menus) lists every Session, Edit, and View command and what it does.

| Menu | Commands |
| --- | --- |
| Session | New session, Open the demo song, Import audio, Save session, Bounce mix |
| Edit | Undo, Redo, Split at playhead, Delete clip |
| View | Arrange, Mix, Zoom in, Zoom out |

Appearance follows the system. SoundFool does not use the stored appearance choice of PhotoFool and VectorFool. Language follows the suite.

## What SoundFool opens

SoundFool imports WAV. Other audio kinds stay outside this session. The file picker accepts `audio/wav` and `.wav`.
