// Windows and their content. A window is an empty native root: the app
// builds its content on the window's compositor (windowRoot / windowDevice)
// and adds webviews from webview.ms.
//
// Usage:
//
//   const main = createWindow("main", defaultOptions("MyApp", 1280 as int32, 800 as int32));
//   if (main === null) return 1;

import {
    ionInit, ionRequestSingleInstance, ionRequestX11, ionCreateWindow, ionCloseWindow, ionWindowCount, ionFindWindow,
    ionShowWindow, ionHideWindow, ionFocusWindow,
    ionWindowTitleBarHeight, ionWindowTitleBarLeading, ionWindowStartDrag, ionWindowTitleBarDoubleClick, ionWindowSetMaximizeButton, ionUnmaximizeWindow, ionWindowIsMaximized, ionSetBadgeCount,
    ionMinimizeWindow, ionMaximizeWindow, ionSetWindowFullscreen, ionWindowIsFullscreen,
    ionSetWindowTitle, ionSetWindowSize, ionSetWindowPosition,
    ionSetWindowAlwaysOnTop, ionSetWindowDecorations, ionWindowRequestUserAttention, ionBeep,
    ionSetWindowContentProtected,
    ionWindowPixelWidth, ionWindowPixelHeight,
    ionFileOpenWindow,
    ionWindowDevice, ionWindowRoot, ionWindowContentXid, ionWindowCommit,
    ionWindowFocusContent, ionWindowSetImeRect, ionWindowSetTextInput, ionWindowSetCursor, ionCursorCreate, ionWindowSetImageCursor, ionWindowSetOptionAsAlt,
    ionWindowSetFramePolicy, ionWindowSetFrameWhenInactive, ionWindowRequestFrame,
    ionWindowFrameRead, ionWindowFrameX, ionWindowFrameY, ionWindowFrameWidth, ionWindowFrameHeight,
    ionWindowFrameMaximized, ionWindowRestoreFrame, ionWindowSetResizeIncrements, ionWindowSetBackgroundColor,
} from "./platform/bridge.h";

// ---- Window flags (mirror bridge.h) ---------------------------------------

const ION_WIN_RESIZABLE:     int32 = 1 as int32;
const ION_WIN_DECORATIONS:   int32 = 2 as int32;
const ION_WIN_ALWAYS_ON_TOP: int32 = 4 as int32;
const ION_WIN_TRANSPARENT:   int32 = 8 as int32;
const ION_WIN_VISIBLE:       int32 = 16 as int32;
const ION_WIN_CENTERED:      int32 = 32 as int32;
const ION_WIN_PANEL:         int32 = 128 as int32;
const ION_WIN_TITLEBAR_OVERLAY: int32 = 256 as int32;

// ---- Window event types (mirror common/windowEvents.h) --------------------

export const AttentionNone:          int32 = 0 as int32;
export const AttentionInformational: int32 = 1 as int32;
export const AttentionCritical:      int32 = 2 as int32;

export const WindowEventCloseRequested: int32 = 1 as int32;
export const WindowEventDestroyed:      int32 = 2 as int32;
export const WindowEventFocused:        int32 = 3 as int32;
export const WindowEventBlurred:        int32 = 4 as int32;
export const WindowEventResized:        int32 = 5 as int32;
export const WindowEventMoved:          int32 = 6 as int32;
export const WindowEventDestroying:     int32 = 7 as int32;

// ---- Types ----------------------------------------------------------------

// Outer top-left in setPosition's units and client size in setSize's; a maximized or full-screen window
// carries the frame it restores to.
export interface WindowFrame {
    x: int32;
    y: int32;
    width: int32;
    height: int32;
    maximized: boolean;
}

export const NoBackgroundColor: int32 = -1 as int32;

export const TitleBarStandard: int32 = 0 as int32;
// The content covers the titlebar: read titleBarInset for the strip to keep clear and call
// startWindowDrag to move the window from it. macOS keeps its traffic lights there; on Windows and
// Linux the app draws minimize, maximize and close itself (setMaximizeButtonRect, isMaximized).
export const TitleBarOverlay: int32 = 1 as int32;

// Logical pixels from the content's top edge (height) and leading edge (leading, the traffic lights).
export interface TitleBarInset {
    height: int32;
    leading: int32;
}

export interface WindowOptions {
    title: string;
    width: int32;
    height: int32;
    resizable: boolean;
    decorations: boolean;
    alwaysOnTop: boolean;
    transparent: boolean;
    visible: boolean;
    center: boolean;
    fullscreen: boolean;
    // macOS: a launcher panel that takes the keys without activating the app and shows on the
    // active Space, over a fullscreen app too (Electron's type: 'panel'). Elsewhere ignored.
    panel: boolean;
    x: int32;
    y: int32;
    // A frame windowFrame gave, fitted onto the monitors that exist now; replaces width, height, x, y and center.
    frame: WindowFrame | null;
    // 0xRRGGBB shown where the app's content does not cover the window yet.
    backgroundColor: int32;
    // TitleBarStandard or TitleBarOverlay.
    titleBar: int32;
}

export interface Window {
    id: int32;
    label: string;
}

export type WindowEventHandler = (label: string, eventType: int32) => void;

export function defaultOptions(title: string, width: int32, height: int32): WindowOptions {
    return {
        title, width, height,
        resizable: true, decorations: true,
        alwaysOnTop: false, transparent: false,
        visible: true, center: false, fullscreen: false, panel: false,
        x: 0 as int32, y: 0 as int32,
        frame: null, backgroundColor: NoBackgroundColor,
        titleBar: TitleBarStandard,
    };
}

function flagsFromOptions(o: WindowOptions): int32 {
    let f: int32 = 0 as int32;
    if (o.resizable)   f = (f | ION_WIN_RESIZABLE)     as int32;
    if (o.decorations) f = (f | ION_WIN_DECORATIONS)   as int32;
    if (o.alwaysOnTop) f = (f | ION_WIN_ALWAYS_ON_TOP) as int32;
    if (o.transparent) f = (f | ION_WIN_TRANSPARENT)   as int32;
    if (o.visible)     f = (f | ION_WIN_VISIBLE)       as int32;
    if (o.center)      f = (f | ION_WIN_CENTERED)      as int32;
    if (o.panel)       f = (f | ION_WIN_PANEL)         as int32;
    if (o.titleBar === TitleBarOverlay) f = (f | ION_WIN_TITLEBAR_OVERLAY) as int32;
    return f;
}

// ---- Lifecycle ------------------------------------------------------------

let _windowOpened = false;

// Opt-in single instance, before the first window. True: this process holds the
// lock. False: an earlier process holds it, our cold-start URL was forwarded to
// it and its window raised; the app decides whether to exit.
export function requestSingleInstance(): boolean {
    if (_windowOpened) throw new Error("requestSingleInstance must be called before the first createWindow");
    return ionRequestSingleInstance() !== (0 as int32);
}

// Opt-in, before the first window. Linux: GDK runs on X11 (XWayland under Wayland), so
// windowContentXid hands out X11 windows; true when the display is X11. Windows, macOS: false.
export function requestX11(): boolean {
    if (_windowOpened) throw new Error("requestX11 must be called before the first createWindow");
    return ionRequestX11() !== (0 as int32);
}

export function createWindow(label: string, options: WindowOptions): Window | null {
    _windowOpened = true;
    if (ionInit() === (0 as int32)) return null as unknown as Window | null;
    const frame = options.frame;
    const deferShow = options.visible && (frame !== null || options.backgroundColor !== NoBackgroundColor || options.fullscreen);
    let flags = flagsFromOptions(options);
    if (deferShow) flags = (flags & ~ION_WIN_VISIBLE) as int32;
    const id = ionCreateWindow(label, options.title, options.width, options.height, flags);
    if (id < (0 as int32)) return null as unknown as Window | null;
    if (options.backgroundColor !== NoBackgroundColor) ionWindowSetBackgroundColor(id, options.backgroundColor);
    if (frame !== null) {
        ionWindowRestoreFrame(id, frame.x, frame.y, frame.width, frame.height, frame.maximized ? (1 as int32) : (0 as int32));
    } else if ((options.x !== (0 as int32) || options.y !== (0 as int32)) && !options.center) {
        ionSetWindowPosition(id, options.x, options.y);
    }
    if (options.fullscreen) ionSetWindowFullscreen(id, 1 as int32);
    if (deferShow) ionShowWindow(id);
    return { id, label } as Window | null;
}

const _destroying: int32[] = [];

export function closeWindow(win: Window): void {
    if (_destroying.includes(win.id) || ionFindWindow(win.label) !== win.id) return;
    _destroying.push(win.id);
    const n = _windowEventHandlers.length;
    for (let i = 0; i < n; i++) _windowEventHandlers[i](win.label, WindowEventDestroying);
    _destroying.pop();
    ionCloseWindow(win.id);
}

export function getWindow(label: string): Window | null {
    const id = ionFindWindow(label);
    if (id < (0 as int32)) return null as unknown as Window | null;
    return { id, label } as Window | null;
}

export function windowCount(): int32 {
    return ionWindowCount() as int32;
}

// ---- Properties -----------------------------------------------------------

export function show(win: Window):               void { ionShowWindow(win.id); }
export function hide(win: Window):               void { ionHideWindow(win.id); }
export function focus(win: Window):              void { ionFocusWindow(win.id); }
export function minimize(win: Window):           void { ionMinimizeWindow(win.id); }
export function maximize(win: Window):           void { ionMaximizeWindow(win.id); }
export function unmaximize(win: Window):         void { ionUnmaximizeWindow(win.id); }
// Read it again on WindowEventResized: the user maximizes a window without the app too.
export function isMaximized(win: Window):        boolean { return ionWindowIsMaximized(win.id) !== (0 as int32); }
// Borderless over the window's whole monitor, and back to the size, position and maximized state it had.
// macOS moves the window to a Space of its own, which takes about a second: size the window before asking.
// While it is full screen, setSize, setPosition and maximize change what it goes back to.
export function setFullscreen(win: Window, on: boolean): void { ionSetWindowFullscreen(win.id, on ? (1 as int32) : (0 as int32)); }
// Read it again on WindowEventResized: the user enters and leaves full screen without the app too.
export function isFullscreen(win: Window):       boolean { return ionWindowIsFullscreen(win.id) !== (0 as int32); }

export function setTitle(win: Window, title: string):                void { ionSetWindowTitle(win.id, title); }
export function setSize(win: Window, width: int32, height: int32):   void { ionSetWindowSize(win.id, width, height); }
export function pixelWidth(win: Window):  int32 { return ionWindowPixelWidth(win.id); }
export function pixelHeight(win: Window): int32 { return ionWindowPixelHeight(win.id); }
// Moves the window's outer frame top-left (title bar and border included) to x, y in screen pixels, on every platform.
export function setPosition(win: Window, x: int32, y: int32):        void { ionSetWindowPosition(win.id, x, y); }
export function setAlwaysOnTop(win: Window, on: boolean):            void { ionSetWindowAlwaysOnTop(win.id, on ? (1 as int32) : (0 as int32)); }
export function requestUserAttention(win: Window, type: int32): void { ionWindowRequestUserAttention(win.id, type); }
export function beep(): void { ionBeep(); }
// A count on the app's Dock icon; 0 clears it. False where the platform shows none (Windows, Linux).
export function setBadgeCount(count: int32): boolean {
    if (ionInit() === (0 as int32)) return false;
    return ionSetBadgeCount(count) !== (0 as int32);
}
export function setDecorations(win: Window, on: boolean):            void { ionSetWindowDecorations(win.id, on ? (1 as int32) : (0 as int32)); }
// The strip an overlay titlebar covers; zero for a standard one, without decorations and in native
// fullscreen. On Windows and Linux the height is the OS titlebar's and leading is 0. It changes with
// fullscreen: read it again on WindowEventResized.
export function titleBarInset(win: Window): TitleBarInset {
    return { height: ionWindowTitleBarHeight(win.id), leading: ionWindowTitleBarLeading(win.id) };
}

// From the handler of a primary-button press in win: the window follows the pointer until the
// button is released, as a drag on the OS's titlebar. Any other time it does nothing.
export function startWindowDrag(win: Window): void { ionWindowStartDrag(win.id); }
// From the double-click handler of an app-drawn titlebar strip: what the OS's own titlebar does on a
// double-click. macOS and Linux follow the user's setting (Fill, Zoom, Minimize or nothing); Windows
// maximizes or restores.
export function titleBarDoubleClick(win: Window): void { ionWindowTitleBarDoubleClick(win.id); }
// Where the app draws its maximize button under TitleBarOverlay, in logical pixels of the content; set
// it again when the button moves, and a zero size when there is none. Windows 11 opens its snap
// layouts over it while the content keeps getting the pointer. It does nothing elsewhere.
export function setMaximizeButtonRect(win: Window, x: int32, y: int32, width: int32, height: int32): void {
    ionWindowSetMaximizeButton(win.id, x, y, width, height);
}
export function setWindowContentProtected(win: Window, on: boolean): void { ionSetWindowContentProtected(win.id, on ? (1 as int32) : (0 as int32)); }

// The frame to pass back as WindowOptions.frame next launch; null once the window is closed.
export function windowFrame(win: Window): WindowFrame | null {
    if (ionWindowFrameRead(win.id) === (0 as int32)) return null as unknown as WindowFrame | null;
    return {
        x: ionWindowFrameX(), y: ionWindowFrameY(),
        width: ionWindowFrameWidth(), height: ionWindowFrameHeight(),
        maximized: ionWindowFrameMaximized() !== (0 as int32),
    } as WindowFrame | null;
}

// A live resize steps the client area in baseWidth + n * cellWidth (and height), physical pixels;
// 0, 0 turns it off. Call again when the cell or the scale changes. macOS steps from the current size,
// so size the window on the grid first; Linux prints "unavailable".
export function setResizeIncrements(win: Window, cellWidth: int32, cellHeight: int32, baseWidth: int32, baseHeight: int32): void {
    ionWindowSetResizeIncrements(win.id, cellWidth, cellHeight, baseWidth, baseHeight);
}

// 0xRRGGBB, or NoBackgroundColor for the platform default.
export function setBackgroundColor(win: Window, rgb: int32): void { ionWindowSetBackgroundColor(win.id, rgb); }

// Per-window file picker. Returns "" on cancel.
export function fileOpen(win: Window): string {
    return ionFileOpenWindow(win.id);
}

// ---- Content ----------------------------------------------------------------

export const FrameOnDemand: int32 = 0 as int32;
export const FrameContinuous: int32 = 1 as int32;

export const CursorArrow: int32 = 0 as int32;
export const CursorHand: int32 = 1 as int32;
export const CursorIbeam: int32 = 2 as int32;
export const CursorCross: int32 = 3 as int32;
export const CursorResizeH: int32 = 4 as int32;
export const CursorResizeV: int32 = 5 as int32;
// An open and a closed hand on macOS and Linux; Windows has neither and shows the four-way move arrow for both.
export const CursorGrab: int32 = 6 as int32;
export const CursorGrabbing: int32 = 7 as int32;
export const CursorNotAllowed: int32 = 8 as int32;

export const OptionAsAltNeither: int32 = 0 as int32;
export const OptionAsAltLeft: int32 = 1 as int32;
export const OptionAsAltRight: int32 = 2 as int32;
export const OptionAsAltBoth: int32 = 3 as int32;

export function windowRoot(win: Window): Ptr<void> { return ionWindowRoot(win.id); }
export function windowDevice(win: Window): Ptr<void> { return ionWindowDevice(win.id); }
// Linux after requestX11: an X11 window over the content area, placed and sized by Ion (bridge.h).
export function windowContentXid(win: Window): int64 { return ionWindowContentXid(win.id); }
export function commit(win: Window): void { ionWindowCommit(win.id); }
export function focusContent(win: Window): void { ionWindowFocusContent(win.id); }
export function setImeRect(win: Window, x: int32, y: int32, w: int32, h: int32): void { ionWindowSetImeRect(win.id, x, y, w, h); }
export function setTextInput(win: Window, on: boolean): void { ionWindowSetTextInput(win.id, on ? 1 as int32 : 0 as int32); }
export function setCursor(win: Window, cursor: int32): void { ionWindowSetCursor(win.id, cursor); }

// A cursor made by createCursor; it lives until the process exits.
export struct ImageCursor {
	id: int32;
}

// A cursor from straight (not premultiplied) RGBA8 pixels, `width * height * 4` bytes with rows
// from the top, its click point at (hotX, hotY) in those pixels. macOS and Linux show it at
// width x height logical units, so a 2x screen doubles it; Windows shows it at its pixel size.
// At most 64 are made per process.
export function createCursor(rgba: uint8[], width: int32, height: int32, hotX: int32, hotY: int32): Result<ImageCursor, string> {
	if (width <= 0 || height <= 0) return Result.err(`createCursor: ${width} x ${height} is not an image size`);
	if (rgba.length !== width * height * 4) {
		return Result.err(`createCursor: ${rgba.length} bytes, but ${width} x ${height} RGBA8 needs ${width * height * 4}`);
	}
	if (hotX < 0 || hotX >= width || hotY < 0 || hotY >= height) {
		return Result.err(`createCursor: hotspot (${hotX}, ${hotY}) is outside the ${width} x ${height} image`);
	}
	const id = ionCursorCreate(rgba[0], width, height, hotX, hotY);
	if (id === (-2 as int32)) return Result.err("createCursor: 64 cursors already made, the most a process holds");
	if (id < 0) return Result.err("createCursor: the platform refused the image");
	return Result.ok({ id });
}

// Shows `cursor` over the window's content until the next setCursor or setImageCursor.
export function setImageCursor(win: Window, cursor: ImageCursor): void { ionWindowSetImageCursor(win.id, cursor.id); }
// macOS only: which Option keys type as Alt (bridge.h ionWindowSetOptionAsAlt).
export function setOptionAsAlt(win: Window, sides: int32): void { ionWindowSetOptionAsAlt(win.id, sides); }
export function setFramePolicy(win: Window, policy: int32): void { ionWindowSetFramePolicy(win.id, policy); }
export function setFrameWhenInactive(win: Window, enabled: boolean): void {
    ionWindowSetFrameWhenInactive(win.id, enabled ? (1 as int32) : (0 as int32));
}
export function requestFrame(win: Window): void { ionWindowRequestFrame(win.id); }

// ---- Window event handler registration ------------------------------------

// Array-push pattern: top-level let with arrow-function init isn't lowered
// by the recompiler (becomes "unlowered ArrowFunction" → undefined module
// init symbol). Empty array + for-of dispatch is the Bug-5-safe shape that
// command.ms / ipc.ms already use.
const _windowEventHandlers: WindowEventHandler[] = [];

// Register a window-event handler. Multiple registrations are allowed —
// every handler fires for every event.
export function onWindowEvent(handler: WindowEventHandler): void {
    _windowEventHandlers.push(handler);
}

let _closeDispatching = false;
let _closePrevented = false;

// Inside an onWindowEvent handler for WindowEventCloseRequested: the window stays open, and the
// app closes it later with closeWindow (Tauri's CloseRequestApi::prevent_close).
export function preventClose(): void {
    if (!_closeDispatching) {
        console.error("[ion] preventClose: called outside a close-requested handler, so no close is held");
        return;
    }
    _closePrevented = true;
}

// Called by ipc.ms runLoop when ionPollEvent returns 3. Internal. A close-requested window is
// closed after the handlers unless one of them called preventClose.
export function dispatchWindowEvent(label: string, eventType: int32): void {
    _closeDispatching = eventType === WindowEventCloseRequested;
    _closePrevented = false;
    const n = _windowEventHandlers.length;
    for (let i = 0; i < n; i++) _windowEventHandlers[i](label, eventType);
    _closeDispatching = false;
    if (eventType === WindowEventCloseRequested && !_closePrevented) {
        const win = getWindow(label);
        if (win !== null) closeWindow(win);
    }
}
