# SDL, the gamepad part (vendored, altered)

SDL 3.4.20 (`f00dc919ca35b9756316e86c4777392de442f9b2`), zlib license in `LICENSE.txt`; `hidapi/` 0.14.0 under the BSD-style license in `hidapi/LICENSE-bsd.txt`.

Source: <https://github.com/godotengine/godot> `thirdparty/sdl` at `1d0a6fe`. Godot keeps the files a gamepad needs and patches out the subsystems it leaves behind (its `thirdparty/README.md` lists the seven patches), so this is not the original SDL. `joystick/virtual` is SDL's own at the same version, which Godot leaves out; only `examples/gamepadVirtual.ms` compiles it. Ion leaves out `patches/`, `update-sdl.sh` and the macOS and iOS drivers.

Windows and Linux compile it from `src/gamepadNative.ms` with Ion's `src/platform/common/sdl/SDL_build_config_private.h`. macOS links the SDL3 library its window host already uses.
