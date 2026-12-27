---
title: Play, record, and bounce
description: Play from the playhead, record a take, and write a WAV of the mix.
icon: play
---

The transport sits under the editor. **Play** starts from the playhead. **Stop** ends playback. **Return** stops and moves the playhead to the start. Space toggles play and stop, unless a text field has the focus. The meters show the mix output. The time readout shows the playhead. Playback stops when the playhead reaches the end of the session.

![The transport under Arrange, with Play, Stop, Return, and Record](/soundfool/arrange.png)

![A selected clip, ready to split or delete](/soundfool/clip.png)

## Record

**Record** asks for the microphone. **Stop recording** ends the take, writes `Take.wav`, and places it on an audio track at the playhead. The new file appears in Files.

The take is mono, 16-bit PCM, at the session rate of 48000 Hz. Arm marks a track and does not gate the take. If the browser refuses the microphone, SoundFool shows the error in the transport.

## Bounce

**Bounce mix** writes a WAV of the session. The file is named after the session. The bounce is stereo at 48000 Hz. It uses the same mix and inserts as playback.

Save the session as well if you want to keep the tracks, clips, and sources. The bounce is the mixed result.
