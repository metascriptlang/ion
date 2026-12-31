// Ion native bridge — public C contract between MS and the platform layer.
//
// Ion is the platform: it owns the OS window, the message pump, the
// compositor root, raw input, the webview engine and OS services. The app
// framework (Neon) builds and drives the content: its own native views and
// Void areas on the window's compositor, and webviews placed wherever its
// tree puts them. Ion does no hit-testing; see "Windows and their content".
//
// Caller (MS) drives the loop via ionPollEvent. Platform callbacks queue
// IPC messages and input records internally; ionPollEvent surfaces them one
// at a time.
//
// Pure C — no Cocoa/Win32/WebView types in signatures so MS-side import
// stays portable.

#ifndef ION_BRIDGE_H
#define ION_BRIDGE_H

// Bridge functions returning text use msString (MS native string), not
// const char*. This matches MS std/ convention (os.h, process.h, crypto/)
// and gives clean call sites on the MS side — no fromC wrappers needed.
// See ~/metascript/recompiler/docs/LANG-INTERLOP.md "Current state vs intent".
#include <stdint.h>
#include "runtime/core/string.h"
#include "common/windowRegistry.h"   // IonWindowId, ION_WINDOW_INVALID

// Lifecycle.
int  ionInit(void);
void ionQuit(void);
// 1: this process holds the app's single-instance lock (or the platform gives one
// instance anyway); 0: an earlier process holds it, our cold-start URL was forwarded
// and its window raised. Same answer on every call; opt-in, never taken by ionInit.
int  ionRequestSingleInstance(void);
// Linux: restricts GDK to its X11 backend (XWayland under a Wayland session) and
// initializes; 1 when the display is X11, also when Ion was already initialized on
// X11. Call before Ion initializes, because GDK picks its backend once. Windows,
// macOS: 0. Opt-in: without it GDK keeps its default order, Wayland first.
int  ionRequestX11(void);

// ---- Windows and their content -------------------------------------------
//
// A window is an empty native root. The app builds everything inside it on
// the window's compositor: its native views, its Void areas (a visual whose
// content is a swapchain or a layer) and webviews (below). Ion composites
// what the app attaches, delivers the window's raw input as records
// (ionPollEvent returns 4) in device pixels of the client area, and never
// decides which piece of content a point belongs to. When the app's
// hit-test lands on a webview it forwards the event with
// ionWebviewForwardPointer, and it moves keyboard focus with
// ionWebviewFocus / ionWindowFocusContent.
//
// Each window is identified by a unique string `label`. The registry holds
// up to ION_MAX_WINDOWS slots. Operations on a destroyed/unknown id are no-ops.
//
// Window creation flags — bitmask passed to ionCreateWindow.
#define ION_WIN_RESIZABLE      (1 << 0)
#define ION_WIN_DECORATIONS    (1 << 1)
#define ION_WIN_ALWAYS_ON_TOP  (1 << 2)
#define ION_WIN_TRANSPARENT    (1 << 3)
#define ION_WIN_VISIBLE        (1 << 4)
#define ION_WIN_CENTERED       (1 << 5)
// A panel (macOS): it takes keyboard focus without activating the app, floats above other
// windows, and shows on the active Space, over a fullscreen app too, as Electron's
// type: 'panel' and Ghostty's quick terminal. Windows and Linux create an ordinary window.
#define ION_WIN_PANEL          (1 << 7)
// The app's content covers the titlebar's strip. macOS: under a transparent titlebar with no title
// text (full-size content view, tao's with_titlebar_transparent + with_fullsize_content_view); AppKit
// keeps the traffic lights. Windows and Linux: no titlebar at all, the app draws its own buttons; the
// window keeps the shadow, the resize edges and the snapping of a titled one.
#define ION_WIN_TITLEBAR_OVERLAY (1 << 8)
#define ION_WIN_DEFAULT        (ION_WIN_RESIZABLE | ION_WIN_DECORATIONS | ION_WIN_VISIBLE)

// Create an empty window. Returns the window id or ION_WINDOW_INVALID if:
//   - label is NULL/empty/duplicate/over ION_LABEL_MAX
//   - all ION_MAX_WINDOWS slots are taken
//   - native creation failed
IonWindowId ionCreateWindow(const char *label, const char *title,
                            int width, int height, int flags);

// Close a window by id, releasing its webviews. Safe with ION_WINDOW_INVALID.
void        ionCloseWindow(IonWindowId id);

// Number of live windows.
int         ionWindowCount(void);

// Look up a window by label. Returns ION_WINDOW_INVALID if no live window
// has the label. Pure registry lookup — same impl on every platform.
IonWindowId ionFindWindow(const char *label);

// Get the label of a live window, or "" if the id is invalid.
msString    ionWindowLabel(IonWindowId id);

// The compositor the content is built on. NULL for an invalid id.
//   ionWindowDevice  Windows: IDCompositionDevice* created on a D2D device
//                    (DCompositionCreateDevice2), so QueryInterface gives
//                    IDCompositionDevice2 / IDCompositionDesktopDevice and
//                    CreateSurface hands out D2D-drawable surfaces. Every
//                    window returns the same device, so a visual can move
//                    between windows and one commit covers all of them.
//                    macOS, Linux: NULL (the toolkit is the compositor).
//   ionWindowRoot    Windows: the IDCompositionVisual* targeted at the window.
//                    macOS: the window's contentView (NSView*).
//                    Linux: a GtkFixed (GtkWidget*) filling the window.
// Ion adds nothing to the root; the app parents its content and webview
// visuals there or below.
void       *ionWindowDevice(IonWindowId id);
void       *ionWindowRoot(IonWindowId id);

// Linux on X11 (ionRequestX11): the XID of an X11 child window of the toplevel,
// created on the first call, covering the content area in device pixels (below
// a client-side header bar) and kept placed and sized by Ion until the window
// closes. It selects no events, so input still reaches the window, and sits
// above everything GTK draws in the window, webviews included. 0 on Wayland,
// on Windows and macOS, and for an invalid id.
int64_t     ionWindowContentXid(IonWindowId id);

// Commit the app's compositor changes as one transaction. Windows:
// IDCompositionDevice::Commit. macOS, Linux: no-op (the toolkit commits).
void        ionWindowCommit(IonWindowId id);

// Keyboard focus goes back to the app's content (key, text and IME records)
// after a webview held it.
void        ionWindowFocusContent(IonWindowId id);

// Where the IME draws its candidate window while the content has focus: the
// caret rect in device pixels of the client area. Set it whenever the caret
// moves.
void        ionWindowSetImeRect(IonWindowId id, int x, int y, int w, int h);

// Off, the content's keys go past the input method: a press is a key record with its layout's text and starts
// no composition, and one in progress is dropped. A webview keeps its own. On by default.
void        ionWindowSetTextInput(IonWindowId id, int on);

// Pointer shape over the content (a webview sets its own while the app
// forwards pointer events to it).
#define ION_CURSOR_ARROW    0
#define ION_CURSOR_HAND     1
#define ION_CURSOR_IBEAM    2
#define ION_CURSOR_CROSS    3
#define ION_CURSOR_RESIZE_H 4
#define ION_CURSOR_RESIZE_V 5
#define ION_CURSOR_GRAB        6
#define ION_CURSOR_GRABBING    7
#define ION_CURSOR_NOT_ALLOWED 8
void        ionWindowSetCursor(IonWindowId id, int cursor);
// An image cursor from straight RGBA8 pixels (width * height * 4 bytes, rows from the top), shown
// at width x height logical units with its click point at (hotX, hotY). Returns an id >= 0, -1 when
// the platform refused the image, -2 when ION_CURSOR_IMAGES are already made. Lives until exit.
#define ION_CURSOR_IMAGES 64
int         ionCursorCreate(const uint8_t *rgba, int width, int height, int hotX, int hotY);
// Shows a cursor from ionCursorCreate over the content; ionWindowSetCursor goes back to a shape.
void        ionWindowSetImageCursor(IonWindowId id, int cursor);

// Which Option keys act as Alt in the content's key records (macOS; Windows
// and Linux have no Option key, so this is a no-op there). A key pressed with
// such an Option skips the input method, so Option+e starts no accent, and its
// text is what the key gives without Option (Option+Shift+b gives "B"); mods
// keep Alt and consumedMods leave it out. Default: neither.
#define ION_OPTION_AS_ALT_NEITHER 0
#define ION_OPTION_AS_ALT_LEFT    1
#define ION_OPTION_AS_ALT_RIGHT   2
#define ION_OPTION_AS_ALT_BOTH    3
void        ionWindowSetOptionAsAlt(IonWindowId id, int sides);

// Window properties. All silently no-op when id is invalid.
void        ionShowWindow(IonWindowId id);
void        ionHideWindow(IonWindowId id);
void        ionFocusWindow(IonWindowId id);
void        ionMinimizeWindow(IonWindowId id);
void        ionMaximizeWindow(IonWindowId id);
void        ionUnmaximizeWindow(IonWindowId id);   // nothing on a window that is not maximized
int         ionWindowIsMaximized(IonWindowId id);
// Borderless over the window's monitor, on macOS in a Space of its own, as the menu's Enter Full Screen.
// Meanwhile a size, position or maximize asked for is the windowed one it goes back to, and
// ionWindowFrameRead and ionWindowIsMaximized answer with it. A hidden window changes once shown.
void        ionSetWindowFullscreen(IonWindowId id, int on);
int         ionWindowIsFullscreen(IonWindowId id);
// W3C's pointer lock: the cursor is hidden and held, motion records go on with p1, p2 (what the pointer
// would have moved, with the OS's acceleration) while x, y stay, and buttons and the wheel reach the
// content only, no webview. It ends when the window loses the focus or closes, and is not taken again by
// itself. Then the cursor is back where it was.
#define ION_LOCK_OK          0
#define ION_LOCK_UNFOCUSED (-1)
#define ION_LOCK_WAYLAND   (-2)   // GDK runs on Wayland, which gives GTK4 no lock: ionRequestX11 first
#define ION_LOCK_REFUSED   (-3)
// raw: p1, p2 are the device's own counts, before the OS's acceleration and the screen's scale.
int         ionWindowLockPointer(IonWindowId id, int raw);
void        ionWindowUnlockPointer(IonWindowId id);
int         ionWindowIsPointerLocked(IonWindowId id);
void        ionSetWindowTitle(IonWindowId id, const char *title);
void        ionSetWindowSize(IonWindowId id, int width, int height);
void        ionSetWindowPosition(IonWindowId id, int x, int y);
void        ionSetWindowAlwaysOnTop(IonWindowId id, int on);
// tao's request_user_attention: ION_ATTENTION_NONE stops a request (Windows), INFORMATIONAL
// bounces the dock once / flashes the taskbar button a few times, CRITICAL until the app
// is active. Nothing while the window is active and not minimized.
#define ION_ATTENTION_NONE          0
#define ION_ATTENTION_INFORMATIONAL 1
#define ION_ATTENTION_CRITICAL      2
void        ionWindowRequestUserAttention(IonWindowId id, int type);
// The system alert sound.
void        ionBeep(void);
// The app's badge count on its Dock icon (macOS, the Dock tile's badge label as tao's
// set_badge_count); 0 clears it. Returns 1 when the platform shows it, 0 on Windows and Linux.
int         ionSetBadgeCount(int count);
// Windows: a native library answers WM_GETOBJECT for the window before Ion's webview host does,
// as a Flutter plugin's top-level window proc delegate: getObject returns 1 with the LRESULT in
// *result, or 0 to leave the message to Ion. disconnect runs on WM_DESTROY, before Ion drops its own
// provider. NULL getObject removes the hook. macOS and Linux have no WM_GETOBJECT: a no-op there.
typedef int  (*IonAutomationGetObject)(void *hwnd, unsigned long long wParam, long long lParam, long long *result);
typedef void (*IonAutomationDisconnect)(void *hwnd);
void        ionWindowSetAutomation(IonWindowId id, IonAutomationGetObject getObject, IonAutomationDisconnect disconnect);
void        ionSetWindowDecorations(IonWindowId id, int on);
// The strip an overlay titlebar covers at the top of the content, in logical pixels: its height (on
// Windows and Linux the height the OS's own titlebar has there) and the width its traffic lights take
// from the leading edge, 0 on Windows and Linux. Both 0 for a standard titlebar, without decorations
// and in native fullscreen.
int         ionWindowTitleBarHeight(IonWindowId id);
int         ionWindowTitleBarLeading(IonWindowId id);
// Moves the window with the pointer while the primary button stays down, as the OS's own titlebar
// drag (tao's drag_window). Only from the handler of a primary-button press in that window; any
// other time it does nothing.
void        ionWindowStartDrag(IonWindowId id);
// What a double-click on the OS's own titlebar does, for a double-click on an app-drawn strip:
// on macOS and Linux the user's choice (Fill, Zoom, Minimize or nothing; gtk-titlebar-double-click),
// on Windows maximize or restore.
void        ionWindowTitleBarDoubleClick(IonWindowId id);
// Where the app draws its maximize button under an overlay titlebar, in logical pixels of the content;
// zero size for none. Windows 11 opens its snap layouts over it, and the content still gets the
// pointer there. Nothing on macOS and Linux.
void        ionWindowSetMaximizeButton(IonWindowId id, int x, int y, int width, int height);
void        ionSetWindowContentProtected(IonWindowId id, int on);

// Current drawable size of the window in PIXELS (content area × backing scale).
// 0 if the id is invalid.
int         ionWindowPixelWidth(IonWindowId id);
int         ionWindowPixelHeight(IonWindowId id);

// Restore frame in ionSetWindowPosition / ionSetWindowSize units; maximized reports what it restores to.
int         ionWindowFrameRead(IonWindowId id);
int         ionWindowFrameX(void);
int         ionWindowFrameY(void);
int         ionWindowFrameWidth(void);
int         ionWindowFrameHeight(void);
int         ionWindowFrameMaximized(void);
void        ionWindowRestoreFrame(IonWindowId id, int x, int y, int width, int height, int maximized);
// Physical pixels; cell 0 turns an axis off. macOS steps from the current size and ignores base.
void        ionWindowSetResizeIncrements(IonWindowId id, int cellW, int cellH, int baseW, int baseH);
// 0xRRGGBB painted where content does not cover yet; -1 restores the default.
void        ionWindowSetBackgroundColor(IonWindowId id, int rgb);

// Per-window file picker. The window param is reserved for future window-
// modal sheet behavior; currently it's application-modal, identical to
// ionFileOpen. Empty string on cancel.
msString    ionFileOpenWindow(IonWindowId id);

// Frame clock, per window. A window asks for frames on demand (one per
// ionWindowRequestFrame) or continuously (every display refresh while it is
// active, or always with ionWindowSetFrameWhenInactive); a minimized or
// hidden window gets none. Each frame is an input record of type 9.
#define ION_FRAME_ON_DEMAND  0
#define ION_FRAME_CONTINUOUS 1

void  ionWindowSetFramePolicy(IonWindowId id, int policy);
void  ionWindowSetFrameWhenInactive(IonWindowId id, int enabled);
void  ionWindowRequestFrame(IonWindowId id);

// ---- Webviews ------------------------------------------------------------
//
// A webview is one element of the app's content: an embedded browser engine
// (WebView2, WKWebView, WebKitGTK) with its own JS runtime that talks to the
// app over Ion's IPC. Ion creates it inside a window and hands out its
// native node; the app parents that node wherever its tree puts it and
// tells Ion the webview's bounds. A webview shows nothing until then.
//
// `label` names the webview for IPC: messages it sends carry its id
// (ionMessageWebviewId), and replies go back to it. Labels are unique per
// process.

typedef int IonWebviewId;
#define ION_WEBVIEW_INVALID (-1)

// Create a webview in `win` that loads `url` once the engine is ready.
// Returns ION_WEBVIEW_INVALID for an unknown window, a missing/duplicate
// label, a full table, or a missing engine (WebView2Loader.dll / runtime).
// The first webview freezes the scheme registry (ionRegisterStaticProtocol,
// ionRegisterAssetScope).
IonWebviewId ionWebviewCreate(IonWindowId win, const char *label, const char *url);

// Close the webview and free its id. Its node is detached from wherever the
// app put it.
void         ionWebviewRelease(IonWebviewId id);

IonWebviewId ionFindWebview(const char *label);
msString     ionWebviewLabel(IonWebviewId id);
IonWindowId  ionWebviewWindow(IonWebviewId id);

// The native node to parent. Windows: IDCompositionVisual* (Ion owns it and
// the browser renders into it). macOS: the WKWebView (NSView*). Linux: the
// WebKitWebView (GtkWidget*).
void        *ionWebviewNode(IonWebviewId id);

// The webview's rect in device pixels of the window's client area. The app
// positions the node in its own tree; Ion needs the absolute rect for the
// engine's size, popups and the IME.
void         ionWebviewSetBounds(IonWebviewId id, int x, int y, int w, int h);
void         ionWebviewSetVisible(IonWebviewId id, int visible);
// Transparent: the page's default background is clear, so content below it
// in the app's tree shows through where the page draws nothing.
void         ionWebviewSetTransparent(IonWebviewId id, int transparent);

void         ionWebviewNavigate(IonWebviewId id, const char *url);
// MS → JS. Evaluates `js` in the webview's main world.
void         ionWebviewEval(IonWebviewId id, const char *js);

// Keyboard focus into the webview; key and text input then reach the page
// directly and produce no input records until ionWindowFocusContent.
void         ionWebviewFocus(IonWebviewId id);

// Forward one pointer event the app's hit-test gave to this webview.
// x,y in device pixels relative to the webview's top-left. button:
// 1 left, 2 right, 3 middle, 4 back, 5 forward (button kinds only).
// delta: wheel notches, positive = away from the user / to the right.
#define ION_POINTER_MOVE    1
#define ION_POINTER_DOWN    2
#define ION_POINTER_UP      3
#define ION_POINTER_WHEEL   4
#define ION_POINTER_HWHEEL  5
#define ION_POINTER_LEAVE   6
void         ionWebviewForwardPointer(IonWebviewId id, int kind, double x, double y,
                                      int button, double delta);

// Pump platform events (SDL+Cocoa on macOS, Win32 on Windows). Caller (MS)
// calls this in a loop. Windows blocks until it has something to return;
// macOS and Linux return 0 after at most 16 ms.
// Return codes:
//   0  idle
//   1  quit requested
//   2  IPC message popped — read via ionMessageName / ionMessagePayload
//   3  window lifecycle event — read via ionWindowEventId / ionWindowEventType
//   4  input record — read via ionInputType / ionInputWindow / ionInputX / ...
//   5  msc's loop has work due (a timer expired or a completion arrived)
//   6  ionWakeLoop was called — run the onWake handlers
//   7  the user asked the app to quit (Cmd+Q, the Quit item, a quit Apple Event; macOS only):
//      run the onExitRequested handlers, and end the loop unless one prevented it
// A close-requested window event leaves the window open: the caller closes it with
// ionCloseWindow unless the app prevented the close.
int  ionPollEvent(void);

// Why the loop ends, valid after ionPollEvent returned 1 or 7: "the last window closed", "SIGTERM",
// "SIGINT", "WM_QUIT", or the source of a quit request on macOS (a quit Apple Event names its sender).
msString ionLoopEndReason(void);

// Call after msRunOnce(0), before ionPollEvent, every turn. Tells the pump
// when msc's loop next needs to run so ionPollEvent can wake for it (Windows:
// a timeout, plus a watcher on msc's completion port; macOS and Linux poll
// every 16 ms and need nothing).
void ionLoopArm(void);

// One record or wake ionPollEvent would return (2, 3, 4 or 6), or 0 when none is ready.
// Never pumps platform messages and never waits. Windows' move/size loop calls it from the
// window proc, macOS's live-resize loop from SDL's live-resize event and the display link;
// Linux has no such loop and returns 0.
int  ionPollReady(void);

// Makes ionPollEvent return 6 once, so the loop thread runs the onWake
// handlers. Callable from any thread, with or without a window; calls made
// before the loop runs them coalesce into one. An idle loop stays asleep
// until it is called.
void ionWakeLoop(void);

// Valid only after ionPollEvent returned 2, until the next ionPollEvent call.
msString     ionMessageName(void);
msString     ionMessagePayload(void);
// Which webview sent the IPC message, or ION_WEBVIEW_INVALID for app-global
// producers (tray, hotkey, notification, deep link).
IonWebviewId ionMessageWebviewId(void);

// Valid only after ionPollEvent returned 3, until the next ionPollEvent call.
// Window lifecycle events. Event types: see ION_EVT_* in common/windowEvents.h.
IonWindowId ionWindowEventId(void);
int         ionWindowEventType(void);

// Valid only after ionPollEvent returned 4 (input record), until the next
// call. Records describe the window's content, never a webview that holds
// keyboard focus. ionInputWindow is the window the record belongs to.
// Pointer coordinates are device pixels, top-left of the client area.
//   1 button  x,y = pointer; p1 = button (1 left, 2 right, 3 middle, 4 back,
//             5 forward), p2 = pressed (1/0)
//   2 motion  x,y = pointer; p1,p2 = movement since the previous pointer
//             record, in device pixels
//   3 wheel   x,y = pointer; p1,p2 = dx,dy (positive = right / away from
//             the user); key = ION_WHEEL_PIXEL: device pixels from a precise
//             device (a trackpad), or ION_WHEEL_LINE: notches, fractional on
//             a high-resolution wheel; phase = ION_SCROLL_PHASE_* of the
//             fingers on a trackpad, momentumPhase = that of the scrolling the
//             OS goes on with after they lift (AppKit phase / momentumPhase, as
//             winit reads them); a mouse wheel has neither. macOS only so far:
//             Windows and Linux leave both at NONE
//   4 key     p1 = ION_KEY_RELEASE/PRESS/REPEAT; key = ION_KEY code (W3C
//             KeyboardEvent.code, name via ionKeyName); scancode = native;
//             mods / consumedMods = ION_MOD_* bits; unshifted = the codepoint
//             the key gives with no modifier (0 when none); text = the UTF-8
//             the press produced (empty for release and for non-text keys);
//             chordText = winit KeyEvent::text: the press's text with every
//             modifier but Ctrl applied, control characters kept (Ctrl+[ is
//             "[", Enter is "\r"; empty for release); allModsText = winit
//             text_with_all_modifiers: every modifier applied, Ctrl included
//             (Ctrl+A is "\x01"), on release and repeat too;
//             windowsVirtualKey = the Win32 VK of wParam, 0 off Windows;
//             imeHandled = 1 when the input method took the key (its text, if
//             any, comes as text and preedit records), so an app that encodes
//             keys itself, as a terminal does, skips it (Ghostty GTK surface.zig
//             im_handled); on press and release alike, and 0 for a press the
//             method only passed through (it committed exactly the key's own
//             text, nothing composed), which carries that text as macOS does.
//             Windows never pushes such a key (VK_PROCESSKEY), so it is always
//             0 there
//   5 text    text = UTF-8 not tied to a key press (IME commit, injected input)
//   6 preedit text = the IME composition in progress (empty = cleared);
//             p1 = caret offset in bytes into text
//   7 focus   p1 = 1 the content gained keyboard focus / 0 lost it
//   8 resize  p1,p2 = client width,height in device pixels; x = scale (DPI/96)
//   9 frame   x = tick time in ms, monotonic
//  10 leave   the pointer left the client area
//  12 edit    key = ION_MENU_ROLE_*: an Edit item of the menu bar was clicked
// The W3C WheelEvent.deltaMode values.
#define ION_WHEEL_PIXEL 0
#define ION_WHEEL_LINE  1
#define ION_SCROLL_PHASE_NONE       0
#define ION_SCROLL_PHASE_MAY_BEGIN  1
#define ION_SCROLL_PHASE_BEGAN      2
#define ION_SCROLL_PHASE_CHANGED    3
#define ION_SCROLL_PHASE_STATIONARY 4
#define ION_SCROLL_PHASE_ENDED      5
#define ION_SCROLL_PHASE_CANCELLED  6

// Linux: an asynchronous input method (fcitx5, IBus with IBUS_ENABLE_SYNC_MODE=0)
// answers for a key after GTK's filter_keypress returned: it re-delivers the event
// it passed through (fcitx5-gtk), commits the key's own text (IBus), commits other
// text or composes. The press's key record, and every later key, text and preedit
// record of its window, waits for that answer; a press with none after this many
// ms is pushed imeHandled, so a method that swallows a key silently, or IBus
// passing through a key without text (an arrow, Ctrl+C), delays it this long.
// IBus answered a pass-through within 0.6 ms of the X event on rtx, the simple
// IM 0.25 ms (test/linux/keyText.sh, 2026-11-07); 50 leaves a slow engine room.
#define ION_IME_ANSWER_TIMEOUT_MS 50

#define ION_KEY_RELEASE 0
#define ION_KEY_PRESS   1
#define ION_KEY_REPEAT  2

#define ION_MOD_SHIFT       (1 << 0)
#define ION_MOD_CTRL        (1 << 1)
#define ION_MOD_ALT         (1 << 2)
#define ION_MOD_SUPER       (1 << 3)
#define ION_MOD_CAPS_LOCK   (1 << 4)
#define ION_MOD_NUM_LOCK    (1 << 5)
#define ION_MOD_SHIFT_RIGHT (1 << 6)
#define ION_MOD_CTRL_RIGHT  (1 << 7)
#define ION_MOD_ALT_RIGHT   (1 << 8)
#define ION_MOD_SUPER_RIGHT (1 << 9)

int         ionInputType(void);
IonWindowId ionInputWindow(void);
double      ionInputX(void);
double      ionInputY(void);
double      ionInputP1(void);
double      ionInputP2(void);
int         ionInputKey(void);
int         ionInputScancode(void);
int         ionInputMods(void);
int         ionInputConsumedMods(void);
int         ionInputUnshifted(void);
msString    ionInputText(void);
msString    ionInputChordText(void);
msString    ionInputAllModsText(void);
int         ionInputWindowsVirtualKey(void);
int         ionInputImeHandled(void);
int         ionInputPhase(void);
int         ionInputMomentumPhase(void);
// ION_INPUT_DROP: the dropped files' paths; x, y the drop point; ionInputText the dropped
// text or URL when the drag carries no file.
int         ionInputPathCount(void);
msString    ionInputPath(int i);

// W3C KeyboardEvent.code name of an ION_KEY code ("KeyA", "ArrowUp"); "" when
// out of range. The table lives in common/keys.c.
msString ionKeyName(int key);

// Open a native file picker (single file, any type). Returns the selected
// path or "" if the user cancelled. The returned buffer is valid until the
// next ionFileOpen call.
msString ionFileOpen(void);

// A native folder chooser whose confirm button reads `prompt`; it may create a folder. Returns the
// chosen folder's absolute path, or "" when cancelled. Blocks like ionFileOpen.
msString ionFolderOpen(const char *prompt);

// Add every label in order, then Run: it blocks until answered and clears the labels.
#define ION_MESSAGE_BOX_DISMISSED   (-1)
#define ION_MESSAGE_BOX_FAILED      (-2)
#define ION_MESSAGE_STYLE_INFO     0
#define ION_MESSAGE_STYLE_WARNING  1
#define ION_MESSAGE_STYLE_CRITICAL 2
void ionMessageBoxAddButton(const char *label);
int  ionMessageBoxRun(const char *title, const char *message, int style);

#define ION_SERVICE_DONE        1
#define ION_SERVICE_NO_WINDOW   0
#define ION_SERVICE_UNSUPPORTED (-1)
#define ION_SERVICE_REFUSED     (-2)
int ionShare(const char *title, const char *text, const char *url);
int ionAnnounce(const char *text);

// Returns the absolute path of the platform's resource directory:
//   macOS:   <bundle>.app/Contents/Resources/
//   Windows: <exe-dir>/resources/
// Returns "" when running in dev mode (no bundle / no resources/ dir next
// to the binary).
msString ionResourcePath(void);

// The app's identifier: the bundle id on macOS and iOS (the process name when unbundled), the
// package name on Android, the executable's name on Windows (without ".exe") and Linux. "" when the OS does not say.
msString ionAppIdentifier(void);

// Android only (android/core/paths.c): the app's own data directory, "" without `ion generate`'s activity.
msString ionAppDataDir(void);

// Android only (android/core/resource.c): the bytes of `path` inside the APK's assets.
// ionAssetStatus reports the calling thread's last read: 1 read, 0 no such asset, -1 no AssetManager attached.
msString ionReadAsset(const char *path);
int      ionAssetStatus(void);

// Toggle content protection on the main window. When on, screen-capture
// frameworks (screenshots, screen recordings, screen sharing) cannot read
// the window's pixels. Useful for windows showing sensitive content.
// `on` non-zero = protect, 0 = allow capture (the default).
void ionSetContentProtected(int on);

// Open `url` in the user's default handler (system browser). Same effect as
// clicking an external link in the webview. 1 when the system took the URL,
// 0 for an empty or unparseable URL or one no handler opened.
int ionOpenExternal(const char *url);

// Text clipboard, UTF-8. Read returns "" when there is no text or the
// clipboard could not be opened. Write returns 1 on success, 0 on failure.
msString ionClipboardRead(void);
int      ionClipboardWrite(const char *text);

// Keychain — secure secret store (macOS only in Phase 4.6; Win/Linux fall
// back to file storage in MS-side wrapper). Items are indexed by
// (service, account). `value` is a UTF-8 string.
//
// Returns:
//   1 — success
//   0 — failure (missing args, Keychain unavailable, permission denied)
//
// ionKeychainGet returns a static buffer valid until the next call to
// ionKeychainGet — same convention as ionFileOpen. Empty string on miss.
int      ionKeychainSet(const char *service, const char *account, const char *value);
msString ionKeychainGet(const char *service, const char *account);
int      ionKeychainDelete(const char *service, const char *account);

// Register a static-mapping URI scheme: <scheme>://localhost/<path> serves
// `<baseDir>/<path>` from disk with auto-detected Content-Type. MUST be
// called before the first ionWebviewCreate; later calls return 0.
//
// Returns:
//   1 — registered
//   0 — frozen (a webview exists) / duplicate scheme / invalid baseDir
//
// Path-traversal (`..`) blocked. Query string + fragment stripped. URL
// percent-decoded. Empty path → /index.html. See protoreg.{h,c} for details.
int ionRegisterStaticProtocol(const char *scheme, const char *baseDir);

// Register the asset:// scheme with an allowlist of root paths. Requests
// to `asset://localhost/<abs-path>` are served only if `<abs-path>` is
// under one of `allowedRoots` (newline-separated absolute paths). MUST be
// called before the first ionWebviewCreate.
//
// Returns:
//   1 — registered
//   0 — frozen / already called / invalid input
int ionRegisterAssetScope(const char *allowedRoots);

// Install a menu-bar (tray) status item with the given title text.
// Click → queues a "tray.click" IPC message and brings the main window forward.
void ionInstallTray(const char *title);
// Same as ionInstallTray but uses a template image. The PNG is rendered as
// template (auto dark/light adapt), sized to 18x18. Pass empty path to clear.
void ionInstallTrayImage(const char *pngPath);
void ionUninstallTray(void);

// ---- App menu bar (macos/chrome/menu.m; common/noMenu.c on Windows and Linux) ----
// ionMenuBegin, then ionMenuAddSubmenu before each menu's items, then ionMenuCommit.
#define ION_MENU_UNSUPPORTED  (-1)
#define ION_MENU_UNKNOWN_KEY  (-2)
#define ION_MENU_UNKNOWN_ROLE (-3)

// Mirror MenuRole in menu.ms.
#define ION_MENU_ROLE_ABOUT        0
#define ION_MENU_ROLE_HIDE         1
#define ION_MENU_ROLE_HIDE_OTHERS  2
#define ION_MENU_ROLE_SHOW_ALL     3
#define ION_MENU_ROLE_QUIT         4
#define ION_MENU_ROLE_CLOSE_WINDOW 5
#define ION_MENU_ROLE_MINIMIZE     6
#define ION_MENU_ROLE_ZOOM         7
#define ION_MENU_ROLE_FULLSCREEN   8
#define ION_MENU_ROLE_UNDO         9
#define ION_MENU_ROLE_REDO         10
#define ION_MENU_ROLE_CUT          11
#define ION_MENU_ROLE_COPY         12
#define ION_MENU_ROLE_PASTE        13
#define ION_MENU_ROLE_SELECT_ALL   14
#define ION_MENU_ROLE_RELOAD       15

int ionMenuBegin(void);
int ionMenuAddSubmenu(const char *title);
int ionMenuAddItem(const char *itemId, const char *title, const char *key, int modifiers);
int ionMenuAddRole(int role);
int ionMenuAddSeparator(void);
int ionMenuCommit(void);
// Which Edit items the window's content can perform now, a mask of 1 << ION_MENU_ROLE_UNDO to
// SELECT_ALL; the rest are greyed while the content has the keyboard. Their keys reach the content
// as key records either way.
void ionWindowSetEditCommands(IonWindowId id, int roles);

// Post an OS notification. `id` identifies it for the click callback.
// First call requests permission; subsequent calls reuse the granted state.
// Click → queues "notification.click" with payload = id. `silent` 1 posts it without a sound,
// 0 with the system's notification sound.
void ionNotify(const char *title, const char *body, const char *id, int silent);

// Register a global hotkey. modifiers is a bitmask: 1=cmd/win, 2=shift, 4=alt,
// 8=ctrl. keyCode is platform-native:
//   macOS:   Carbon virtual key code (e.g. 37 for 'L')
//   Windows: Win32 virtual-key code (e.g. VK_L = 0x4C)
// MS-side `keyCodeFromName(...)` in src/hotkey.ms returns the right code for
// the build target. `id` distinguishes hotkeys for the unregister/event path.
// Hit → queues "hotkey" with payload = id (as string).
// Returns:
//    1 — registered successfully
//    0 — slot table full (16 hotkeys max)
//   -1 — OS registration failed (combo already taken or invalid keycode)
int  ionRegisterHotkey(int modifiers, int keyCode, int id);
void ionUnregisterHotkey(int id);

// ---- System fonts (macos/core/font.m on macOS and iOS; windows/core/font.c; common/noFont.c) ----
//
// Installed font files with a glyph for `codepoint`, best first: the emoji face for
// emoji presentation, CoreText's answer from `family` ("" = the system UI font),
// then every face covering it ranked by style. ionFindSystemFonts returns the count
// and keeps the list; ionSystemFontPath/ionSystemFontIndex read entry `i`, the index
// being the face inside a collection file (.ttc), 0 for a single-face file.
int      ionFindSystemFonts(int codepoint, int emoji, int weight, int italic, const char *family);
msString ionSystemFontPath(int i);
int      ionSystemFontIndex(int i);

// Makes every face in the font file at `path` nameable by the platform text stack for this
// process (CoreText on macOS and iOS, GDI's private fonts on Windows). 1 when registered or
// already registered, 0 when the file is missing, unreadable or not a font.
int      ionRegisterFont(const char *path);

// ---- Gamepads (common/gamepad.c, SDL on every desktop platform; web/gamepad.c, the page's) ----
//
// Call ionGamepadUpdate once, then read: every other call describes that moment. A slot holds one
// connected controller; ionGamepadInstance is its number in this run, 0 for an empty slot. Axes
// (left x, y, right x, y; down and right positive) and buttons are in the order of the W3C Gamepad
// standard mapping, buttons and triggers from 0 to 1.
#define ION_GAMEPAD_SLOTS        16
#define ION_GAMEPAD_BUTTONS      17
#define ION_GAMEPAD_LEFT_TRIGGER 6
int      ionGamepadStart(void);  // 0, or -1 with the reason in ionGamepadError
msString ionGamepadError(void);
void     ionGamepadUpdate(void);
int      ionGamepadInstance(int slot);
msString ionGamepadId(int slot);  // Chromium's form: "Name (STANDARD GAMEPAD Vendor: 045e Product: 0b13)"
double   ionGamepadAxis(int slot, int axis);
double   ionGamepadButton(int slot, int button);
int      ionGamepadRumble(int slot, double strong, double weak, int ms);  // 0 when it cannot rumble

// ---- Audio (common/audio.c, miniaudio on every platform) -------------------
//
// Ids are >= 0. A negative return is an error: a miniaudio result code or an
// ION_AUDIO_E_* code; ionAudioErrorName turns either into text. Stream and
// recording calls block on the calling (MetaScript) thread, never the device thread.
// ionAudioSoundRate is pitch: speed and pitch move together.

const char *ionAudioErrorName(int code);

int      ionAudioSoundLoad(const char *path);
int      ionAudioSoundUnload(int id);
int      ionAudioSoundPlay(int id);
int      ionAudioSoundPause(int id);
int      ionAudioSoundStop(int id);
int      ionAudioSoundSeek(int id, double ms);
int      ionAudioSoundSetVolume(int id, double volume);
int      ionAudioSoundSetMuted(int id, int muted);
int      ionAudioSoundSetLooping(int id, int looping);
int      ionAudioSoundSetRate(int id, double rate);
int      ionAudioSoundPlaying(int id);
int      ionAudioSoundFinished(int id);   // 1 once after the end, then 0
int      ionAudioSoundLooping(int id);
int      ionAudioSoundMuted(int id);
double   ionAudioSoundVolume(int id);
double   ionAudioSoundRate(int id);
double   ionAudioSoundPositionMs(int id);
double   ionAudioSoundDurationMs(int id);

int      ionAudioOutOpen(int sampleRate, int channels, int bufferFrames);
int      ionAudioOutWrite(int id, const float *samples, int frames);   // interleaved f32; blocks while the ring is full, refused under Emscripten
int      ionAudioOutFree(int id);   // frames a write takes now without waiting
int      ionAudioOutUnderruns(int id);
int      ionAudioOutClose(int id);
int      ionAudioInOpen(int sampleRate, int channels, int bufferFrames);
int      ionAudioInRead(int id, float *out, int frames);   // blocks until `frames` frames arrive
int      ionAudioInOverruns(int id);
int      ionAudioInClose(int id);

int         ionAudioRecordStart(const char *path, int sampleRate, int channels);   // WAV, 16-bit
int         ionAudioRecordPause(int id);
int         ionAudioRecordResume(int id);
int         ionAudioRecordStop(int id);
int         ionAudioRecordClose(int id);
int         ionAudioRecordRecording(int id);
double      ionAudioRecordDurationMs(int id);
const char *ionAudioRecordPath(int id);

// ---- Web Audio (common/webAudio.c; web/webAudio.c in a browser) --------------
// Handles are pointers here and numbers in a browser. A context is dropped after the handles of its nodes; a
// node let go plays to its end. Times are seconds of the context's clock.

void  *ionWebContext(void);                                 // plays on the default output; NULL when it cannot, and why:
int    ionWebContextError(void);
void  *ionWebOffline(int channels, int length, double rate);
void   ionWebRender(void *context, void *samples, int until);   // an offline context's frames up to `until`
void   ionWebContextDrop(void *context);
double ionWebTime(void *context);
double ionWebRate(void *context);
int    ionWebState(void *context);                          // 0 suspended, 1 running, 2 closed, 3 interrupted
void   ionWebSetState(void *context, int state);
void  *ionWebDestination(void *context);
void  *ionWebListener(void *context);

void  *ionWebSamples(int channels, int frames, double rate);   // silence; NULL without memory
void  *ionWebEncoded(const uint8_t *bytes, int size, double rate);
void  *ionWebDecode(void *encoded);                         // samples, or NULL for bytes no decoder takes
void   ionWebSamplesDrop(void *samples);
int    ionWebSamplesChannels(void *samples);
int    ionWebSamplesFrames(void *samples);
double ionWebSamplesRate(void *samples);
void   ionWebSamplesRead(void *samples, int channel, float *data);
void   ionWebSamplesWrite(void *samples, int channel, const float *data);

void  *ionWebNode(void *context, int kind);                 // 2 buffer source, 3 gain, 4 panner, 5 stereo panner, 7 analyser
void   ionWebNodeDrop(void *node);
int    ionWebConnect(void *from, void *to);                 // 0 when they are of two contexts
int    ionWebDisconnect(void *from, void *to);              // from all when `to` is NULL; 0 when not connected
void   ionWebField(void *node, int field, double value);
void   ionWebParam(void *node, int param, int kind, double value, double time, double constant);   // 0 set, 1 linear, 2 exponential, 3 target, 4 cancel
void   ionWebParamSet(void *node, int param, double value);
double ionWebParamValue(void *node, int param);
void   ionWebSourceSamples(void *node, void *samples);
void   ionWebSourceStart(void *node, double when, double offset, double duration);   // to the end when `duration` is negative
void   ionWebSourceStop(void *node, double when);
int    ionWebSourceEnded(void *node);
void   ionWebNewest(void *node, int size, float *into, int count);   // the first `count` of the `size` frames an analyser took last, up to ionWebTime
int    ionWebEndsSocket(void);                              // gets a byte once a source or a media has ended, or a context closed; -1 without one
void   ionWebEndsTell(void);                                // that byte, from any thread, unless one waits already
void   ionWebEndsHeard(void);                               // before asking which ended, so a later end sends the next

void  *ionWebMedia(const uint8_t *bytes, int size);         // a file to be decoded while it plays, from a copy of its bytes; NULL without a thread for it
int    ionWebMediaOpen(void *media);                        // 0 or a miniaudio error; once, on any thread
int    ionWebMediaError(void *media);                       // what it gave
void   ionWebMediaDrop(void *media);
void  *ionWebMediaNode(void *context, void *media);         // the one node it is heard through
void   ionWebMediaClose(void *media, void *node);           // stops it for good and lets its file go
void   ionWebMediaPause(void *media);
void   ionWebMediaPlay(void *media);
int    ionWebMediaState(void *media);                       // 0 paused, 1 playing, 2 ended
void   ionWebMediaLoop(void *media, int loop);
void   ionWebMediaSeek(void *media, double seconds);
double ionWebMediaTime(void *media);
double ionWebMediaDuration(void *media);                    // NaN until it is open
// In a browser only, where these are promises: each gives a number to ask ionWebPageGiven with, which says 0
// while it waits, -1 when it was refused, else the samples or 1.
int    ionWebPageChange(void *context, int kind, double when);   // 0 suspend, 1 resume, 2 close, 3 suspend at `when`
int    ionWebPageDecode(void *context, const uint8_t *bytes, int size);
int    ionWebPageRender(void *context);
int    ionWebPageGiven(int promise);
void  *ionWebPageMedia(const char *url);
int    ionWebPageMediaPlay(void *media);
const char *ionWebPageMediaError(void *media);              // "" while there is none
const char *ionWebPageRefusal(void);                        // why ionWebPageGiven said -1

// ---- Media device permission (platform/*/security/mediaAccess.*) -----------
// ionMediaRequest blocks until the user answers: call it from a spawn, never the loop thread.
// A return is ION_MEDIA_GRANTED | DENIED | UNDETERMINED, OR-ed with ION_MEDIA_CAN_ASK, or negative.

#define ION_MEDIA_MICROPHONE    0
#define ION_MEDIA_CAMERA        1

#define ION_MEDIA_GRANTED       0
#define ION_MEDIA_DENIED        1
#define ION_MEDIA_UNDETERMINED  2
#define ION_MEDIA_STATE_MASK    0xff
#define ION_MEDIA_CAN_ASK       0x100

#define ION_MEDIA_E_UNAVAILABLE (-1)   // the OS API could not be reached
#define ION_MEDIA_E_SANDBOX     (-2)   // inside Flatpak: a portal path is not built
#define ION_MEDIA_E_QUERY       (-3)   // the OS API answered with a failure
#define ION_MEDIA_E_KIND        (-4)   // not ION_MEDIA_MICROPHONE or ION_MEDIA_CAMERA

int         ionMediaAccess(int kind);
int         ionMediaRequest(int kind);
const char *ionMediaErrorName(int code);

// ---- OTA auto-update install (macOS) -------------------------------------
// Builds on a verified .dmg path (download + sha256 + ed25519 already done
// in std/ion update.ms). Stateless: each function takes everything it needs
// and returns its result, so MS-side apply() can interleave progress UI and
// error handling between primitives.
//
//   ionUpdateMountDmg: `hdiutil attach -nobrowse` at a fresh /tmp/ion-mount-
//     <uuid>. Returns the mount-point path on success, "" on failure.
//
//   ionUpdateFindAppInVolume: scan the mount point for the first .app at the
//     volume root. Returns the absolute .app path on success, "" if none.
//
//   ionUpdateReplaceApp: ditto <src> beside <dest>, then swap it in
//     atomically; one admin prompt only when <dest>'s directory is not
//     writable. -2 when the copy fails, -3 on user cancel, -4 when the swap
//     fails (the previous app stays in place).
//
//   ionUpdateUnmountDmg: hdiutil detach -force.
//
//   ionUpdateRelaunchAndExit: spawn a detached helper shell that polls for
//     the current pid to die and then `open`s the new .app; immediately
//     _exit(0) so the OS releases the running binary lock. Never returns
//     on success.
msString ionUpdateMountDmg(const char *dmgPath);
msString ionUpdateFindAppInVolume(const char *mountPoint);
int      ionUpdateReplaceApp(const char *srcAppPath, const char *destAppPath);
int      ionUpdateUnmountDmg(const char *mountPoint);
int      ionUpdateRelaunchAndExit(const char *destAppPath);

// ---- IPC message contract -------------------------------------------------
//
// When a platform event fires (tray click, notification click, deeplink, etc.)
// the platform layer MUST enqueue an IPC message that MS-side `listen()`
// handlers can pattern-match on. The name + payload shape is part of the
// public contract and identical across platforms — porting a new OS means
// matching this table, not redesigning it.
//
//   name                   payload          fires from
//   ---------------------  ---------------  -------------------------------
//   "ping"                 any              JS code calling window.__ion__.invoke
//   "tray.click"           ""               OS tray icon clicked
//   "menu.click"           <item-id>        app menu item clicked or its key pressed (macOS)
//   "notification.click"   <notif-id>       OS notification clicked
//   "hotkey"               <hotkey-id>      global hotkey hit
//   "deeplink"             <url>            URL-scheme handler invoked
//   "console.log"          <message>        webview console.log() (also warn/error/info)
//   "console.warn"         <message>        ↑
//   "console.error"        <message>        ↑
//   "console.info"         <message>        ↑
//   <custom>               <any>            JS code's own window.__ion__.invoke calls
//
// Phase 1 Windows stubs for tray/notify/hotkey do NOT enqueue these messages
// (they're no-ops). Phase 3 + Phase 4 wire the real implementations and MUST
// emit the message names above with the same payload semantics, or MS-side
// listeners written against the mac contract will silently break on Windows.

#endif
