// Reads AprilTag markers (family 36h11) in a grey picture. Used when the player shoots
// or aims: the marker on a player's vest says who they are.
#include <jni.h>
#include <stdlib.h>
#include "apriltag/apriltag.h"
#include "apriltag/tag36h11.h"

static apriltag_detector_t *td;
static apriltag_family_t *tf;

// Answer: n, then per marker: id, hamming, margin, center x, y, then 4 corners x, y.
JNIEXPORT jfloatArray JNICALL
Java_com_arshooter_ar_Vision_detectTags(JNIEnv *env, jclass cls, jbyteArray data, jint w, jint h, jfloat decimate) {
	if (td == NULL) {
		tf = tag36h11_create();
		td = apriltag_detector_create();
		apriltag_detector_add_family_bits(td, tf, 1);
		td->nthreads = 2;
		td->refine_edges = true;
		td->decode_sharpening = 0.25;
	}
	td->quad_decimate = decimate;
	jbyte *buf = (*env)->GetByteArrayElements(env, data, NULL);
	image_u8_t im = { .width = w, .height = h, .stride = w, .buf = (uint8_t *) buf };
	zarray_t *dets = apriltag_detector_detect(td, &im);
	(*env)->ReleaseByteArrayElements(env, data, buf, JNI_ABORT);
	int n = zarray_size(dets);
	int len = 1 + n * 13;
	jfloat *out = (jfloat *) malloc(sizeof(jfloat) * len);
	out[0] = (jfloat) n;
	for (int i = 0; i < n; i++) {
		apriltag_detection_t *d;
		zarray_get(dets, i, &d);
		jfloat *o = out + 1 + i * 13;
		o[0] = (jfloat) d->id;
		o[1] = (jfloat) d->hamming;
		o[2] = d->decision_margin;
		o[3] = (jfloat) d->c[0];
		o[4] = (jfloat) d->c[1];
		for (int k = 0; k < 4; k++) {
			o[5 + k * 2] = (jfloat) d->p[k][0];
			o[6 + k * 2] = (jfloat) d->p[k][1];
		}
	}
	apriltag_detections_destroy(dets);
	jfloatArray arr = (*env)->NewFloatArray(env, len);
	(*env)->SetFloatArrayRegion(env, arr, 0, len, out);
	free(out);
	return arr;
}
