---
title: SoundFool
description: Record, edit, and mix audio in the browser.
icon: audio-lines
---

SoundFool is the audio app in the WebStudio suite. A session holds tracks, clips, notes, and WAV sources. Playback, mixing, recording, and bounce stay on this device. The session rate is 48000 Hz.

![SoundFool Arrange with the demo song on four tracks](/soundfool/arrange.png)

![SoundFool Mix with Gain on the Drums insert](/soundfool/insert.png)

Open [SoundFool](https://dbrrt.github.io/webstudio/sound/) from the suite, or from the WebStudio menu in the top bar. The Files panel sits on the left. Arrange or Mix fills the middle. Properties sit on the right. The transport sits at the bottom.

## What it does

- **Session:** new session, demo song, WAV import, save, undo, and redo.
- **Arrange:** audio and instrument tracks, clip waveforms, playhead, overview, and zoom.
- **Clips:** select, move, split at the playhead, and delete.
- **Notes:** add a short note on the note roll, and remove a note.
- **Mix:** volume from −60 to +12 dB, balance, mute, solo, arm, and one visible insert per strip.
- **Inserts:** Gain, Tone, Squeeze, Echo, and Room. Arrange holds four insert slots on the selected track.
- **Transport:** play, stop, return, record from the microphone, meters, and a time readout.
- **Bounce:** write a stereo WAV of the mix, using the same inserts as playback.

SoundFool is a working DAW core. It does not host CLAP, VST3, or Audio Units. It does not import MP3, AIFF, FLAC, or MIDI files. Video, surround, notation, tempo maps, and automation lanes are not in the current page.

## Your files

**Import audio** reads a `.wav` file and places it on an audio track at the playhead. **Record** writes `Take.wav` and places that take on an audio track.

**Save session** downloads a `.soundfool` file. That file holds the session and its WAV sources. The current page does not list Open session.

**Bounce mix** writes a WAV of the session, named after the session.

## What you need

- A current or previous major version of Chrome, Edge, Firefox, or Safari.
- WebAssembly.
- A microphone, and permission from the browser, only when you record a take.

## Guides

- [Getting started](/soundfool/start): open the demo, play it, mix it, and bounce a WAV.
- [Menus](/soundfool/menus): every Session, Edit, and View command.
- [Session and files](/soundfool/session): demo, WAV import, save, undo, and the Files panel.
- [Arrange](/soundfool/arrange): tracks, clips, the playhead, split, and delete.
- [Notes](/soundfool/notes): the note roll on an instrument track.
- [Mix](/soundfool/mix): faders, mute, solo, and inserts.
- [Play, record, and bounce](/soundfool/bounce): transport, microphone takes, and WAV bounce.
