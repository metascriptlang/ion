// Android's part of common/audio.c: a relative path is a file in the APK, read where it lies.

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <android/asset_manager.h>
#include <jni.h>
#include <stdio.h>
#include "../../../../vendor/miniaudio/miniaudio.h"

extern AAssetManager *ionAndroidAssets;
void ionAudioHold(int held);

static int assetRead(void *asset, char *out, int size) { return AAsset_read(asset, out, (size_t)size); }
static fpos_t assetSeek(void *asset, fpos_t offset, int whence) { return (fpos_t)AAsset_seek64(asset, offset, whence); }
static int assetClose(void *asset) { AAsset_close(asset); return 0; }

FILE *ionAudioOpen(const char *path) {
	if (path[0] == '/') return fopen(path, "rb");
	AAsset *asset = ionAndroidAssets ? AAssetManager_open(ionAndroidAssets, path, AASSET_MODE_RANDOM) : NULL;
	if (!asset) return NULL;
	FILE *file = funopen(asset, assetRead, NULL, assetSeek, assetClose);
	if (!file) AAsset_close(asset);
	return file;
}

static ma_result vfsOpen(ma_vfs *vfs, const char *path, ma_uint32 mode, ma_vfs_file *file) {
	(void)vfs;
	if (mode != MA_OPEN_MODE_READ) return MA_ACCESS_DENIED;
	*file = ionAudioOpen(path);
	return *file ? MA_SUCCESS : MA_DOES_NOT_EXIST;
}

static ma_result vfsInfo(ma_vfs *vfs, ma_vfs_file file, ma_file_info *info) {
	(void)vfs;
	off_t at = ftello(file);
	if (at < 0 || fseeko(file, 0, SEEK_END) != 0) return MA_BAD_SEEK;
	info->sizeInBytes = (ma_uint64)ftello(file);
	return fseeko(file, at, SEEK_SET) == 0 ? MA_SUCCESS : MA_BAD_SEEK;
}

ma_vfs *ionAudioVfs(void) {
	static ma_default_vfs vfs;
	ma_default_vfs_init(&vfs, NULL);
	vfs.cb.onOpen = vfsOpen;
	vfs.cb.onInfo = vfsInfo;
	return &vfs;
}

JNIEXPORT void JNICALL Java_dev_ion_audio_SoundPause_hold(JNIEnv *env, jclass cls, jboolean held) {
	(void)env; (void)cls;
	ionAudioHold(held);
}
