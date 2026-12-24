# miniaudio (vendored)

miniaudio 0.11.24 (2026-01-17), single header, public domain or MIT-0 (license text at the end of `miniaudio.h`).

Source: <https://github.com/mackron/miniaudio> tag 0.11.24. One change of Ion's, marked `Ion:` in `miniaudio.h`: a stream's load advances its order counter before it signals, because a failed load's stream is freed by the thread that waits, and the late write made a later load wait forever (0.11.26 still has it).
