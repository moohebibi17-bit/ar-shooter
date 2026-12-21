LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)
LOCAL_MODULE := arshooter_tags
LOCAL_C_INCLUDES := $(LOCAL_PATH)/apriltag
LOCAL_SRC_FILES := tags_jni.c \
	apriltag/apriltag.c apriltag/apriltag_quad_thresh.c apriltag/tag36h11.c \
	$(patsubst $(LOCAL_PATH)/%,%,$(wildcard $(LOCAL_PATH)/apriltag/common/*.c))
LOCAL_CFLAGS := -O3 -std=gnu99 -Wno-everything -DNDEBUG
LOCAL_LDLIBS := -lm -llog
include $(BUILD_SHARED_LIBRARY)
