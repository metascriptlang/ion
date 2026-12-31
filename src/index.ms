// Ion — single-window webview shell for MetaScript.
//
// Public entry point. Re-exports the runtime surface that apps consume.
// Sub-modules are organized by capability. Build directives (compile
// bridge.m, link SDL3 + Cocoa + WebKit + Carbon + UserNotifications)
// live in ipc.ms — the canonical bridge consumer — so re-export-only
// modules like this one don't drop them.

export { resourcePath, resourceUrl, readResource } from "./window";
export { listen, messageWebviewId, runLoop, loopEndReason, Handler } from "./ipc";
export {
	createWebview, releaseWebview, getWebview, webviewById, webviewWindowId, webviewNode,
	setWebviewBounds, setWebviewVisible, setWebviewTransparent,
	navigate, evalJs, focusWebview, forwardPointer, emit, emitTo, emitAll,
	Webview, PointerMove, PointerDown, PointerUp, PointerWheel, PointerHWheel, PointerLeave,
} from "./webview";
export {
	onPointer, onKey, onText, onImePreedit, onFocus, onResize, onFrame, onDrop, onEditCommand, keyName, keyMods,
	PointerEvent, DropEvent, PointerKind, DeltaMode, ScrollPhase, KeyEvent, KeyAction, KeyMod,
	PointerHandler, KeyHandler, TextHandler, PreeditHandler, FocusHandler, ResizeHandler, FrameHandler, DropHandler,
	EditCommandHandler,
} from "./input";
export { lockPointer, unlockPointer, isPointerLocked, PointerLockOptions } from "./pointerLock";
export { onWake, WakeHandler } from "./wake";
export { onExitRequested, preventExit, quit, ExitRequestedHandler } from "./exit";
export { command, Command } from "./command";
export {
	createWindow, closeWindow, getWindow, windowCount, requestSingleInstance, requestX11, defaultOptions,
	show, hide, focus, minimize, maximize, unmaximize, isMaximized, setFullscreen, isFullscreen, setMaximizeButtonRect,
	setTitle, setSize, setPosition, pixelWidth, pixelHeight,
	setAlwaysOnTop, setDecorations, setWindowContentProtected,
	setBadgeCount,
	titleBarInset, TitleBarInset, startWindowDrag, titleBarDoubleClick, TitleBarStandard, TitleBarOverlay,
	windowFrame, WindowFrame, setResizeIncrements, setBackgroundColor, NoBackgroundColor,
	requestUserAttention, AttentionNone, AttentionInformational, AttentionCritical, beep,
	fileOpen, onWindowEvent, preventClose,
	windowRoot, windowDevice, windowContentXid, commit, focusContent, setImeRect, setTextInput, setCursor, createCursor, setImageCursor, ImageCursor,
	setFramePolicy, setFrameWhenInactive, requestFrame, FrameOnDemand, FrameContinuous,
	CursorArrow, CursorHand, CursorIbeam, CursorCross, CursorResizeH, CursorResizeV, CursorGrab, CursorGrabbing, CursorNotAllowed, Window, WindowOptions,
	setOptionAsAlt, OptionAsAltNeither, OptionAsAltLeft, OptionAsAltRight, OptionAsAltBoth,
	WindowEventCloseRequested, WindowEventDestroyed,
	WindowEventFocused, WindowEventBlurred,
	WindowEventResized, WindowEventMoved, WindowEventDestroying,
} from "./windowManager";
export { openFile, openFolder, messageBox, MessageStyle } from "./dialog";
export { share } from "./share";
export { announce } from "./announce";
export { readClipboardText, writeClipboardText } from "./clipboard";
export { openExternal } from "./shell";
export { setContentProtected } from "./security";
export { setSecret, getSecret, deleteSecret } from "./keychain";
export { registerStaticProtocol, registerAssetScope } from "./protocol";
export { installTray, installTrayImage, uninstallTray } from "./tray";
export { setAppMenu, setEditCommands, MenuItem, MenuItemKind, MenuRole, Submenu } from "./menu";
export { findSystemFonts, registerFont, FontRequest, Presentation, SystemFont } from "./font";
export { appIdentifier, appDataDir } from "./paths";
export { notify } from "./notify";
export {
	registerHotkey, registerHotkeyKey,
	tryRegisterHotkey, tryRegisterHotkeyKey, HotkeyResult,
	unregisterHotkey, keyCodeFromName,
} from "./hotkey";
export {
	loadSound, unloadSound, playSound, pauseSound, stopSound, seekSound,
	setSoundVolume, setSoundMuted, setSoundLooping, setSoundRate, soundStatus,
	openAudioOutput, writeAudioOutput, audioOutputFree, audioOutputUnderruns, closeAudioOutput,
	openAudioInput, readAudioInput, audioInputOverruns, closeAudioInput,
	startRecording, pauseRecording, resumeRecording, stopRecording, closeRecording, recordingStatus,
	SoundStatus, RecordingStatus, PcmStream,
} from "./audio";
export {
	AudioContext, OfflineAudioContext, BaseAudioContext, AudioContextState, AudioBuffer, AudioParam, AudioNode,
	AudioBufferSourceNode, AudioElement, MediaElementAudioSourceNode, GainNode, PannerNode, StereoPannerNode, AudioListener, DistanceModelType,
} from "./webAudio";
export {
	getGamepads, onGamepadConnected, onGamepadDisconnected, stick, StandardButton,
	Gamepad, GamepadButton, GamepadHapticActuator, GamepadEffectParameters, GamepadHandler, Stick,
} from "./gamepad";
export { microphoneAccess, requestMicrophoneAccess, cameraAccess, requestCameraAccess, MediaAccess } from "./permission";
export { ModCmd, ModShift, ModAlt, ModCtrl } from "./mods";
export { check, download, apply, checkWebview, applyWebview, UpdateConfig, UpdateInfo } from "./update";
