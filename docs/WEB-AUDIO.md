# Web Audio: why it is built this way

`src/webAudio.ms` is the W3C Web Audio API. What is there, what is not and what was measured per platform is the
row in [`TODO.md`](../TODO.md). This file holds what the code cannot say: the reasons, the numbers behind them
and what was tried. Measured 2026-12-24 at tree `01fc9fa2c0cc` unless a line says otherwise; the pages and probes were
run in Chrome 159.

## In a browser the page's own nodes play

Mixing in wasm was tried and dropped. On a page blocked for 50 ms a ScriptProcessorNode of 1024 frames gave 279
of 760 ms wrong; the page's own source had no jump at 250 ms. An AudioWorklet over shared memory needs a
cross-origin isolated page, which costs calls to other sites; Godot went back to one thread for it
(godotengine.org, "progress report: web export in 4.3").

## Elsewhere Ion renders the graph, miniaudio is the device and the decoder

- The graph follows the W3C text (`webaudio/web-audio-api` `index.bs` at f0d739d: a message queue swapped at each
  block of 128 frames, nodes in topological order) and `web-audio-api-rs` at e64160d (`src/render/graph.rs`,
  `can_free`: a node goes once its handle is dropped, nothing feeds it and it has nothing left to play).
- miniaudio's own spatializer is not used: straight ahead it is 3 dB under Chrome's panner (0.0050 against 0.0071
  for a 0.2 signal at 0, 0, -20).
- Where the standard and Chrome differ, Ion does as Chrome, because that is what a game was heard in.
  `examples/webAudioScenes.py` compares the two. A ramp starts from the last event however old it is; a ramp
  cancelled under way keeps the value it reached, where the text restores the one before it.
- The device closes after 30 s of silence while the clock goes on, as Chromium's `SilentSinkSuspender`
  (`media/base/silent_sink_suspender.cc`, 30 s in `renderer_webaudiodevice_impl.cc`).

## A streamed file

`AudioElement` is as much of HTMLAudioElement as music needs. One thread decodes every stream ahead of what is
heard, as miniaudio's resource manager does; React Native Audio API has one for each (`DecodingDaemon.cpp` at
cac4715), whose numbered seeks are taken here.

- **A looping element has a gap in a browser.** Chrome is silent for 5.5 to 8.5 ms at every seam, for wav, flac,
  mp3, ogg and opus alike, at 44100 and 48000 Hz, so another file format does not help. The same files looped by
  an AudioBufferSourceNode have none. Natively neither has one.
- Three minutes of stereo take about 62 MB decoded, which is what a looping AudioBufferSourceNode costs instead.
- `pause()` cuts at once, as Chrome does; a fade is the gain's.
- miniaudio 0.11.24, dr_mp3: the cursor counts the silence an encoder puts before the sound and the length does
  not, so a seek forward lands early by it (1105 frames, 25.1 ms, on three LAME-tagged tracks) and a seek from the
  start does not. A stream therefore seeks from the start each time. `loadSound` of a file over ten seconds goes
  through the same call in miniaudio's resource manager; what it does there was read, not run.

## Traps for the next change

- A test of a loop must look for a break in the wave, not compare one round with the next: a fault at the seam is
  in every round.
- 48000 / 44100 is no whole number, so a converted file may start its next round between two frames. The seam is
  then one frame off a file decoded whole, and that is right.
- A quiet sine counted by a threshold loses the frames around zero: 60 dB down, 0.0001 cut 6% of a tone the
  Windows loopback had heard whole.
