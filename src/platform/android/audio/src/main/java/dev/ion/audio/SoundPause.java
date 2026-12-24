package dev.ion.audio;

import android.app.Activity;
import android.app.Application;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;

// Holds an app's sounds while its own activity is not in front (android/core/audio.c), as Godot does: another
// activity in the same app, such as a full-screen ad, plays its own. A provider only because the system creates
// one before the first activity.
public final class SoundPause extends ContentProvider implements Application.ActivityLifecycleCallbacks {
	private static native void hold(boolean held);

	private Class<?> own;

	// The library that holds the native is loaded by the activity's onCreate, so nothing calls it before this.
	@Override
	public void onActivityResumed(Activity activity) {
		if (own == null) own = activity.getClass();
		if (own == activity.getClass()) hold(false);
	}

	@Override
	public void onActivityPaused(Activity activity) {
		if (own == activity.getClass()) hold(true);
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
	@Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) { return null; }
	@Override public String getType(Uri uri) { return null; }
	@Override public Uri insert(Uri uri, ContentValues values) { return null; }
	@Override public int delete(Uri uri, String selection, String[] args) { return 0; }
	@Override public int update(Uri uri, ContentValues values, String selection, String[] args) { return 0; }
}
