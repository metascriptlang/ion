# miniaudio (vendored)

miniaudio 0.11.26 (2026-10-31), single header, public domain or MIT-0 (license text at the end of `miniaudio.h`).

Source: <https://github.com/mackron/miniaudio> tag 0.11.26. One change of Ion's, marked `Ion:` in `miniaudio.h`: a stream's load advances its order counter before it signals, because a failed load's stream is freed by the thread that waits, and the late write made a later load wait forever (upstream still has it).
