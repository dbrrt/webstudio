---
title: Mix a session
description: Balance tracks, pan them, and add inserts.
icon: sliders-horizontal
---

![SoundFool Mix with channel strips for the demo song](/soundfool/mix.png)

![Mix with Gain on the Drums insert](/soundfool/insert.png)

The Mix view shows one strip per track. Arrange also keeps volume, balance, mute, solo, and arm on each track header.

| Control | Range | What it does |
| --- | --- | --- |
| Volume | −60 to +12 dB | Sets the track level |
| Balance | −1 to 1 | Moves the track from left to right |
| Mute | On or off | Silences the track |
| Solo | On or off | Plays only the soloed tracks |
| Arm | On or off | Marks the track. A take still records from the microphone. |
| Insert | None, Gain, Tone, Squeeze, Echo, Room | Runs one built-in processor on the strip |

## Inserts

An insert is a built-in processor on the track. Arrange holds four insert slots on the selected track. Mix shows the first insert on each strip. The processors run in the Zig engine, the same path that bounce uses.

| Insert | What it does |
| --- | --- |
| Gain | Changes the level |
| Tone | Tilts lows, mids, and highs |
| Squeeze | Compresses peaks above a threshold, then makes up gain |
| Echo | Adds a delayed copy, with mix and feedback |
| Room | Adds a short room tail |

The current page chooses the insert kind. It does not show sliders for the insert parameters.

If the session has no tracks, Mix says **Add a track to mix.**
