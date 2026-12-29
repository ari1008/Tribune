// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#include <jni.h>
#include "_cgo_export.h"

#define NAME(f) Java_com_ari1008_tribune_tailnet_Node_##f

static jstring given(JNIEnv *env, char *text) {
    if (!text) return NULL;
    jstring result = (*env)->NewStringUTF(env, text);
    TailnetFree(text);
    return result;
}

JNIEXPORT void JNICALL NAME(interfaces)(JNIEnv *env, jobject self, jstring text) {
    const char *t = (*env)->GetStringUTFChars(env, text, NULL);
    TailnetInterfaces((char *)t);
    (*env)->ReleaseStringUTFChars(env, text, t);
}

JNIEXPORT jstring JNICALL NAME(start)(JNIEnv *env, jobject self, jstring dir, jstring name, jstring control, jstring saved) {
    const char *d = (*env)->GetStringUTFChars(env, dir, NULL), *n = (*env)->GetStringUTFChars(env, name, NULL);
    const char *c = (*env)->GetStringUTFChars(env, control, NULL), *s = (*env)->GetStringUTFChars(env, saved, NULL);
    char *error = TailnetStart((char *)d, (char *)n, (char *)c, (char *)s);
    (*env)->ReleaseStringUTFChars(env, dir, d);
    (*env)->ReleaseStringUTFChars(env, name, n);
    (*env)->ReleaseStringUTFChars(env, control, c);
    (*env)->ReleaseStringUTFChars(env, saved, s);
    return given(env, error);
}

JNIEXPORT jstring JNICALL NAME(status)(JNIEnv *env, jobject self) { return given(env, TailnetStatus()); }

JNIEXPORT jint JNICALL NAME(open)(JNIEnv *env, jobject self, jstring host, jint port) {
    const char *h = (*env)->GetStringUTFChars(env, host, NULL);
    int door = TailnetOpen((char *)h, port, 0);
    (*env)->ReleaseStringUTFChars(env, host, h);
    return door;
}

JNIEXPORT jstring JNICALL NAME(nextKeys)(JNIEnv *env, jobject self, jintArray seen) {
    jint version;
    (*env)->GetIntArrayRegion(env, seen, 0, 1, &version);
    int moved = version;
    char *text = TailnetNextKeys(&moved);
    version = moved;
    (*env)->SetIntArrayRegion(env, seen, 0, 1, &version);
    return given(env, text);
}

JNIEXPORT void JNICALL NAME(wake)(JNIEnv *env, jobject self) { TailnetWake(); }
JNIEXPORT void JNICALL NAME(leave)(JNIEnv *env, jobject self) {
    TailnetFree(TailnetSignOut());
    TailnetStop();
}
