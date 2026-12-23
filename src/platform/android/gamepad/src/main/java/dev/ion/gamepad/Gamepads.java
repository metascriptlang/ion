package dev.ion.gamepad;

import android.app.Activity;
import android.app.Application;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.hardware.input.InputManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Window;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.util.HashSet;
import java.util.Set;

// Reads the controllers of an app's activities at their window, before any view, and keeps their state in C
// (android/core/gamepad.c). A provider only because the system creates one before the first activity.
public final class Gamepads extends ContentProvider
	implements Application.ActivityLifecycleCallbacks, InputManager.InputDeviceListener {
	private static final int[] BUTTONS = {
		KeyEvent.KEYCODE_BUTTON_A, KeyEvent.KEYCODE_BUTTON_B, KeyEvent.KEYCODE_BUTTON_X, KeyEvent.KEYCODE_BUTTON_Y,
		KeyEvent.KEYCODE_BUTTON_L1, KeyEvent.KEYCODE_BUTTON_R1, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.KEYCODE_BUTTON_R2,
		KeyEvent.KEYCODE_BUTTON_SELECT, KeyEvent.KEYCODE_BUTTON_START,
		KeyEvent.KEYCODE_BUTTON_THUMBL, KeyEvent.KEYCODE_BUTTON_THUMBR,
		KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT,
		KeyEvent.KEYCODE_BUTTON_MODE,
	};
	private static final int LEFT_TRIGGER = 6, UP = 12, DOWN = 13, LEFT = 14, RIGHT = 15;

	private final Set<Integer> known = new HashSet<>();
	private final Set<Window> watched = java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());
	private InputManager input;

	private static native void attach();
	private static native void connected(int device, String id);
	private static native void disconnected(int device);
	private static native void button(int device, int button, float value);
	private static native void sticks(int device, float leftX, float leftY, float rightX, float rightY);
	private static native void rest();

	// The library that holds the natives is loaded by the activity's onCreate, so nothing calls them before this.
	@Override
	public void onActivityResumed(Activity activity) {
		if (input == null) {
			attach();
			input = (InputManager) activity.getSystemService(Context.INPUT_SERVICE);
			input.registerInputDeviceListener(this, null);
			for (int device : input.getInputDeviceIds()) onInputDeviceAdded(device);
		}
		if (watched.add(activity.getWindow())) watch(activity.getWindow());
	}

	@Override
	public void onActivityPaused(Activity activity) {
		rest();
	}

	@Override
	public void onInputDeviceAdded(int id) {
		InputDevice device = InputDevice.getDevice(id);
		if (device == null || device.isVirtual() || known.contains(id)) return;
		int sources = device.getSources();
		boolean gamepad = (sources & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD
			|| (sources & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK;
		if (!gamepad || !device.hasKeys(KeyEvent.KEYCODE_BUTTON_A)[0]) return;
		known.add(id);
		connected(id, String.format("%s (STANDARD GAMEPAD Vendor: %04x Product: %04x)",
			device.getName(), device.getVendorId(), device.getProductId()));
	}

	@Override
	public void onInputDeviceRemoved(int id) {
		if (known.remove(id)) disconnected(id);
	}

	@Override
	public void onInputDeviceChanged(int id) {
		if (!known.contains(id)) onInputDeviceAdded(id);
	}

	private void watch(Window window) {
		Window.Callback original = window.getCallback();
		window.setCallback((Window.Callback) Proxy.newProxyInstance(Window.Callback.class.getClassLoader(),
			new Class<?>[] { Window.Callback.class }, (proxy, method, args) -> {
				String name = method.getName();
				if (name.equals("dispatchKeyEvent") && key((KeyEvent) args[0])) return true;
				if (name.equals("dispatchGenericMotionEvent") && motion((MotionEvent) args[0])) return true;
				try {
					return method.invoke(original, args);
				} catch (InvocationTargetException e) {
					throw e.getCause();
				}
			}));
	}

	private boolean key(KeyEvent event) {
		if (!known.contains(event.getDeviceId())) return false;
		for (int i = 0; i < BUTTONS.length; i++) {
			if (BUTTONS[i] != event.getKeyCode()) continue;
			if (event.getRepeatCount() == 0) button(event.getDeviceId(), i, event.getAction() == KeyEvent.ACTION_DOWN ? 1 : 0);
			return true;
		}
		return false;
	}

	private boolean motion(MotionEvent event) {
		int id = event.getDeviceId();
		if (!known.contains(id) || (event.getSource() & InputDevice.SOURCE_JOYSTICK) != InputDevice.SOURCE_JOYSTICK
			|| event.getAction() != MotionEvent.ACTION_MOVE) return false;
		InputDevice device = event.getDevice();
		boolean onZ = has(device, MotionEvent.AXIS_Z) && has(device, MotionEvent.AXIS_RZ);
		sticks(id, event.getAxisValue(MotionEvent.AXIS_X), event.getAxisValue(MotionEvent.AXIS_Y),
			event.getAxisValue(onZ ? MotionEvent.AXIS_Z : MotionEvent.AXIS_RX),
			event.getAxisValue(onZ ? MotionEvent.AXIS_RZ : MotionEvent.AXIS_RY));
		trigger(event, device, LEFT_TRIGGER, MotionEvent.AXIS_LTRIGGER, MotionEvent.AXIS_BRAKE);
		trigger(event, device, LEFT_TRIGGER + 1, MotionEvent.AXIS_RTRIGGER, MotionEvent.AXIS_GAS);
		if (has(device, MotionEvent.AXIS_HAT_X)) {
			button(id, LEFT, event.getAxisValue(MotionEvent.AXIS_HAT_X) < 0 ? 1 : 0);
			button(id, RIGHT, event.getAxisValue(MotionEvent.AXIS_HAT_X) > 0 ? 1 : 0);
		}
		if (has(device, MotionEvent.AXIS_HAT_Y)) {
			button(id, UP, event.getAxisValue(MotionEvent.AXIS_HAT_Y) < 0 ? 1 : 0);
			button(id, DOWN, event.getAxisValue(MotionEvent.AXIS_HAT_Y) > 0 ? 1 : 0);
		}
		return true;
	}

	private static boolean has(InputDevice device, int axis) {
		return device.getMotionRange(axis, InputDevice.SOURCE_JOYSTICK) != null;
	}

	private static void trigger(MotionEvent event, InputDevice device, int button, int axis, int older) {
		if (has(device, axis)) button(event.getDeviceId(), button, event.getAxisValue(axis));
		else if (has(device, older)) button(event.getDeviceId(), button, event.getAxisValue(older));
	}

	static boolean rumble(int id, float strong, float weak, int ms) {
		InputDevice device = InputDevice.getDevice(id);
		if (device == null) return false;
		if (Build.VERSION.SDK_INT < 31) return vibrate(device.getVibrator(), strong * 0.6f + weak * 0.4f, ms);
		VibratorManager manager = device.getVibratorManager();
		int[] motors = manager.getVibratorIds();
		if (motors.length == 0) return false;
		if (motors.length == 1) return vibrate(manager.getVibrator(motors[0]), strong * 0.6f + weak * 0.4f, ms);
		return vibrate(manager.getVibrator(motors[0]), strong, ms) & vibrate(manager.getVibrator(motors[1]), weak, ms);
	}

	private static boolean vibrate(Vibrator vibrator, float intensity, int ms) {
		if (!vibrator.hasVibrator()) return false;
		int amplitude = Math.round(intensity * 255);
		if (amplitude < 1 || ms < 1) vibrator.cancel();
		else if (Build.VERSION.SDK_INT < 26) vibrator.vibrate(ms);
		else vibrator.vibrate(VibrationEffect.createOneShot(ms, amplitude));
		return true;
	}

	@Override
	public boolean onCreate() {
		((Application) getContext().getApplicationContext()).registerActivityLifecycleCallbacks(this);
		return true;
	}

	@Override public void onActivityCreated(Activity activity, Bundle state) {}
	@Override public void onActivityStarted(Activity activity) {}
	@Override public void onActivityStopped(Activity activity) {}
	@Override public void onActivitySaveInstanceState(Activity activity, Bundle state) {}
	@Override public void onActivityDestroyed(Activity activity) {}
	@Override public Cursor query(Uri uri, String[] columns, String where, String[] values, String order) { return null; }
	@Override public String getType(Uri uri) { return null; }
	@Override public Uri insert(Uri uri, ContentValues values) { return null; }
	@Override public int delete(Uri uri, String where, String[] values) { return 0; }
	@Override public int update(Uri uri, ContentValues values, String where, String[] args) { return 0; }
}
