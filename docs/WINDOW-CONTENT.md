# Window content

How an Ion window holds content, and why it has this shape. The contract itself is
`src/platform/bridge.h`, sections "Windows and their content" and "Webviews"; the MetaScript
surface is `src/windowManager.ms`, `src/webview.ms` and `src/input.ms`.

## The split

Ion is the platform; the app framework (Neon) executes. Decided by the person on 2026-10-14/15
("Ion chỉ là platform/nền tảng, cung cấp runtime/môi trường"; "WebView chỉ là một native
component thôi - không phải root của Ion"; every app goes Ion → Neon → Void, so Ion is no longer a
Tauri alternative).

| concern | Ion | the app (Neon) |
|---|---|---|
| window | OS window, compositor root, D2D-backed device (Windows) | — |
| content | composites what the app attaches | its view tree, Void areas, where each webview sits |
| input | raw window records in device pixels | hit-testing, focus, dispatch, pointer forwarding into webviews |
| loop | OS message pump, vsync clock | what each frame does (`requestFrame`, policies) |
| webview | engine, IPC routed by webview label | placement, bounds, when it gets input and focus |

A window is an empty native root. One mechanism places content: a webview, a Void area and the
app's native views are all nodes the app parents in the window's tree; a full-window `<Void>`
(Terminator, a game) is a node whose frame is the window's bounds, not a separate mode.

## Why the app hit-tests

React Native for Windows does it this way: Fabric hit-tests its own component tree and routes
into foreign content as a leaf (`~/projects/react-native-windows` at `1f59db1`,
`vnext/Microsoft.ReactNative/Fabric/Composition/ContentIslandComponentView.cpp:194-212`,
`CompositionEventHandler.cpp:425-460`), while `ReactNativeWin32App` owns the message loop. Neon has
to hit-test its views anyway, so an element tree in Ion would be a second tree kept in sync with
the first.

Rejected:

- **An element tree with z-order and hit-testing in Ion.** Two trees; a native button over a
  webview needs Ion to know Neon's tree.
- **A content-root API beside the old render surface** (the proposal of 2026-10-14). It kept the
  fixed Above / webview / Below order and Ion's routing (`ionCompRoute`, input regions), which
  cannot put a native view over a webview and still give it the click.
- **A per-window flag for the D2D-backed device.** One more mode; the device is chosen when the
  window is created, so a forgotten flag fails at run time.

The webview follows Tauri 2: `Window::add_child(WebviewBuilder, position, size)`
(`~/metascript/refs/tauri` at `107f93a`, `crates/tauri/src/window/mod.rs:1226`), wry's
`with_bounds` / `build_as_child` (`~/metascript/refs/wry` at `6642074`, `src/lib.rs:1477,1571`), and
IPC routed by the webview's label (`crates/tauri/src/ipc/protocol.rs:32-35`). On Windows the
concrete form is Microsoft's visual-hosting sample: the app owns the DirectComposition root, the
webview renders into a child visual, the app positions it and forwards pointer input with
`SendMouseInput` (`~/projects/WebView2Samples` at `bd0048f`,
`SampleApps/WebView2APISample/ViewComponent.cpp:122-146,586-595,737-842,912-919`).

## Where Ion still chooses a webview itself

Two OS queries are synchronous and cannot wait for a round trip through the app, so Ion picks the
webview by its bounds, preferring the one the app last forwarded pointer input to
(`webviewAt` in `src/platform/windows/webview/host.cpp`):

- **OLE drag and drop.** `IDropTarget::DragOver` must answer with an effect during the drag loop.
- **UI Automation.** `ElementProviderFromPoint` and fragment navigation; the root lists every
  webview as a child. The accessibility tree of the app's native views is the app's to provide.

Touch and pen are no longer routed by Ion: `WM_POINTER*` falls through to `DefWindowProc`, Windows
promotes it to mouse messages, and those reach the app as pointer records like any other.

## Frame clock

One clock per window (`src/platform/common/frameClock.c`, rules pinned by
`test/common/frameClock.ms`). The tick reaches MS as input type 9, so the render step stays on the
loop thread.

| window state | `FrameOnDemand` (application UI) | `FrameContinuous` (game) |
|---|---|---|
| active | one frame per `requestFrame` | every vsync |
| inactive, visible | one frame per request | none, unless `setFrameWhenInactive(win, true)` |
| minimized, or cloaked (Windows) | none; the request waits | none |

Windows learns of a cloak from a WinEvent hook on `EVENT_OBJECT_CLOAKED` / `UNCLOAKED`
(`windows/core/window.c`); a cloaked window is still active and not minimized, so without the hook
it kept its 165 Hz. A resize requests a frame. With nothing due, the Windows loop blocks in
`MsgWaitForMultipleObjectsEx` and the vsync thread parks.

**Windows tick source.** A thread waits on `DCompositionWaitForCompositorClock` (Windows 11) only
while a window is due a frame. `DwmFlush` was measured as the alternative and rejected: the same
165 Hz and the same jitter, but 105% of one core (10.5 s CPU in 10 s), because it busy-waits. A
DXGI frame-latency waitable needs the swapchain created with its flag, and the renderer owns the
swapchain. On Windows 10 the entry point is missing: Ion prints `[ion] frame clock:
DCompositionWaitForCompositorClock not found` and sends no frames.

Measured 2026-09-24, when the clock was keyed per render surface (the tick source is unchanged), on
this Windows 11 box (RTX 5090, 164 Hz display), msc v0.2.55 (build `65985605`), 10 s after 3 s of
warm-up, a D3D11 clear plus `Present(1)` per frame:

| | before: 16 ms poll loop | after: frame clock |
|---|---|---|
| idle (nothing requested) | 33 wakeups/s, ~7 M cycles/s | 0 frames, loop thread 0.000 M cycles/s |
| continuous | 32.0–33.2 Hz, sd 2.1–3.8 ms, p99 up to 47.6 ms | 165.0 Hz, sd 0.07–0.10 ms, p99 6.25–6.32 ms |
| on demand, a click every 100 ms | — | 93 posted clicks → 93 frames |
| continuous, another window active | — | 0 frames; 1657 at 165 Hz with FrameWhenInactive |
| continuous, minimized | — | 0 frames |
| continuous, cloaked 5 s by `DWMWA_CLOAK` | — | 0 frames (801 with the hook removed) |

**macOS tick source.** A `CADisplayLink` from the content host of the first visible window
(`macos/core/frame.m`), as Linux ticks from GTK's frame clock, runs while a window is due a
frame and pauses 12 ticks after the last one, because a link made for each frame of a pan gave them
unevenly (`examples/frameOnDemandMacos.ms`). Its callback fires only while the Cocoa run loop runs, so `ionPollEvent` pumps on every
turn and takes the tick before a wake; returning a pending wake before the pump starved the
frames (66 of 240 under a wake flood). The callback nudges the loop's wait like every other
producer (`macos/webview/poll.m`). A window covered by other windows counts as not visible
through `SDL_WINDOW_OCCLUDED`, which Windows lacks.

## Traps measured on macOS

- **A native view over a webview must take `mouseDown` itself.** AppKit hit-tests and gives the
  click to the top view, but a plain `NSView` (or a label in it) leaves `mouseDown` to its
  responder chain, and the page under it received the click (measured 2026-10-18: `pointerdown`
  at 250,10 CSS px for a click on the badge). A view that implements `mouseDown`,
  `rightMouseDown` and `otherMouseDown` keeps it (`ContentPanel` in
  `examples/content/contentMac.m`). Ion's pointer records arrive either way: they come from a
  local event monitor, not from the host view.
- **The root is not flipped.** `windowRoot` is SDL's contentView with a bottom-left origin, while
  every coordinate Ion takes or reports is device pixels from the top-left. A child placed by its
  top keeps its distance from the bottom when the window's height changes, until the app places
  it again on the resize record; an app can parent its own flipped, autoresizing container in the
  root instead.

## Traps measured on Windows

- **`IDCompositionVisual::AddVisual(child, insertAbove, NULL)` inverts `insertAbove`.** With a NULL
  reference, `FALSE` puts the child in front of every sibling and `TRUE` behind them. Measured
  2026-10-15: a badge added last with `TRUE` drew under the webview; with `FALSE` it drew over it.
  The old `ION_SURFACE_ABOVE` path used `TRUE, NULL`, so an "above" surface sat below.
- **A second DComp device's visual parents into Ion's tree** (measured 2026-10-14: `AddVisual`
  and both `Commit`s returned S_OK and its D2D content rendered), but the two devices commit
  separately, so one change can split across two displayed frames. Ion keeps one device, shared
  by every window: each window has its own `IDCompositionTarget` and root visual on it, so a
  visual can move between windows and one `Commit` lands every window's change together.
- **The device on a D2D device hosts WebView2 unchanged** (measured 2026-10-14 and again by the
  examples below).

## Void areas on Linux

Void draws only on X11 (GLX or EGL on an X11 `Window`, void `docs/EMBED.md` "Linux: two drivers
in one binary"), while GTK4 on a Wayland session gives Ion a Wayland surface and no X11 window. So
an app that hosts Void areas calls `requestX11()` before its first window: GDK then opens only its
X11 backend (`gdk_set_allowed_backends`), which under GNOME on Wayland is XWayland. It is opt-in,
like `requestSingleInstance`, because a webview-only app keeps native Wayland. On a session with no X server
the call returns false, because GTK fails to initialize.

`windowContentXid(win)` is the area Void draws into: an X11 child of the toplevel (an X window per
Ion window, as Neon has one area per window) at the origin of the content area in device pixels,
which sits below a client-side header bar and inside a compositor's shadow margin
(`gtk_native_get_surface_transform`), sized to `pixelWidth` x `pixelHeight` and re-placed at every
resize and scale change. Void creates its own child inside it and Ion never draws there. Limits
that follow from X11:

- **It covers everything GTK draws in the window**, a WebKitGTK webview included, because GTK4
  renders every widget into the toplevel's one surface and an X child sits above its parent's
  content. A webview and a Void area cannot overlap; place webviews beside the area.
- **No alpha between them**: X11 does not composite a child with its parent, so a Void area
  covers what is behind it whatever its alpha.
- **Input is meant to reach GTK**: neither Ion's child nor Void's selects events, so X propagates
  pointer and key events to the toplevel. Not run yet: no probe sends input through the area.
- **Destroy Void's view on `WindowEventDestroying`**: closing destroys the XID and Void's child
  with it, so a later `viewDestroy` acts on a dead window over Void's own X connection. Every
  close goes through `closeWindow`, which gives the handlers `WindowEventDestroying` while the
  window and its XID still exist (Win32's `WM_DESTROY`); `WindowEventDestroyed` follows.

Measured 2026-11-05 by `test/linux/contentXid.sh` (Ion's Linux C linked without MetaScript, run
under Xvfb on rtx); results in `TODO.md`. In that run GDK's process-wide X error handler is
replaced after Void's `voidLinuxViewInit` (Void's `releaseErrorHandler` sets `NULL`, Xlib's
default, which exits the process on the next X error GDK expected to trap); reported to Void.

## Measured

2026-10-15, Windows 11, msc v0.3.3 (`9a4775dc`), WebView2 Runtime installed:

- `examples/nativeContent.ms`: an empty window, a D2D panel with DirectWrite text, a webview child
  at (480,24) 560×520 and a native badge over its corner. Clicks posted to the window's own HWND
  logged `host click: panel at 200,120`, `host click: badge at 980,44` (the badge over the webview
  got the click), and `webview.click: 220,236` from the page for a click at (700,260), so the
  forwarded point is webview-local. A key posted after focus returned to the content logged
  `host key: KeyA`. A `PrintWindow(PW_RENDERFULLCONTENT)` capture showed the panel, the webview and
  the badge drawn over it.
- `examples/helloWebview.ms` through `examples/content/page.ms` (one webview filling the window):
  `auto-probe: ipc alive`, `MS command addNumbers(100, 23)` and the page's `received pong` reply,
  which travels back to the sending webview by id.

2026-10-16, Windows 11, msc v0.3.4 (`fd03df3e`): `examples/multiWindow.ms` runs two such windows at
once; its results are in `TODO.md` under "Multi-window, measured".

2026-10-18, macOS 26.6 (Retina scale 2, 120 Hz), msc v0.3.4 (`3e645dc4c`):

- `examples/contentInputMacos.ms`: the nativeContent layout driven by NSEvents posted to the
  app's own queue. The panel and the badge over the webview got their clicks, the page got none
  for the badge and `110,118` CSS px for a click at (700,260); key focus moved to the webview on
  its click and back to the content on a panel click; key, text and preedit records as listed in
  `TODO.md`.
- `examples/frameStarve.ms` and `examples/frameStateMacos.ms`: the frame clock table above holds
  on macOS, numbers in `TODO.md`.

Not measured: Linux input records, a real foreground session with physical input on Windows
(the harness cannot take the foreground), IME composition through a real input method on Windows
and Linux. On macOS the probe drives every pointer record and Apple's Vietnamese Telex, and a
physical trackpad and keyboard were checked by hand; numbers in `TODO.md`.
