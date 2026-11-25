// libmpv's wakeup callback as plain C, not a Dart NativeCallable.
//
// media-kit hands mpv_set_wakeup_callback a NativeCallable.listener. The Dart
// runtime deletes that trampoline when its isolate shuts down and aborts the
// process if native code calls it afterwards. Flutter tears the isolate down
// without waiting for Player.dispose(), and libmpv's threads outlive it, so
// the next wakeup is fatal ("Callback invoked after it has been deleted",
// media-kit #1477). This shim posts the handle address to a Dart port instead:
// no native code holds a pointer into the VM, and a post to a closed port is a
// no-op. Dart hands in Dart_PostCObject itself (NativeApi.postCObject), so
// unlike the usual dart_api_dl.c bundle nothing here collides with other
// plugins that ship their own copy.
//
// The same teardown gap leaks the player: nothing runs dispose() either, so
// libmpv keeps decoding for a dead isolate. media_kit attaches a NativeFinalizer
// to each player whose callback is mpv_wakeup_finalize.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "include/dart_native_api.h"

typedef bool (*dart_post_cobject_fn)(Dart_Port, Dart_CObject *);
typedef void (*mpv_set_wakeup_callback_fn)(void *ctx, void (*cb)(void *), void *d);
typedef int (*mpv_command_async_fn)(void *ctx, uint64_t userdata, const char **args);
typedef void (*mpv_terminate_destroy_fn)(void *ctx);

typedef struct {
  Dart_Port port;
  void *ctx;
  dart_post_cobject_fn post;
  mpv_set_wakeup_callback_fn clear_wakeup;
  mpv_command_async_fn quit;
  mpv_terminate_destroy_fn terminate;
  int32_t full_teardown;
} mpv_wakeup_t;

void *mpv_wakeup_new(int64_t port, void *ctx, dart_post_cobject_fn post,
                     mpv_set_wakeup_callback_fn clear_wakeup, mpv_command_async_fn quit,
                     mpv_terminate_destroy_fn terminate, int32_t full_teardown) {
  mpv_wakeup_t *w = malloc(sizeof *w);
  if (w == NULL) return NULL;
  *w = (mpv_wakeup_t){(Dart_Port)port, ctx, post, clear_wakeup, quit, terminate, full_teardown};
  return w;
}

// Called on an mpv thread. Must not call back into libmpv.
static void mpv_wakeup_cb(void *userdata) {
  const mpv_wakeup_t *w = userdata;
  Dart_CObject msg;
  memset(&msg, 0, sizeof msg);
  msg.type = Dart_CObject_kInt64;
  msg.value.as_int64 = (int64_t)(intptr_t)w->ctx;
  w->post(w->port, &msg);
}

void *mpv_wakeup_fn(void) { return (void *)&mpv_wakeup_cb; }

// NativeFinalizer callback: the isolate is shutting down with the player still
// alive. media_kit detaches this on a normal dispose, before its own teardown.
//
// full_teardown (Android): mpv_terminate_destroy, which frees everything. Safe
// there because media_kit_video's Android output uses vo=mediacodec_embed and
// never creates a render context. Elsewhere (iOS) that call aborts ("Broken API
// use") while a VideoController's render context is alive, and Flutter releases
// media_kit_video's plugins only after the Dart isolate is gone, so only quit is
// sent: it stops the core and releases decoders and audio output, and the parked
// core thread leaks until the process exits (which on iOS is imminent).
void mpv_wakeup_finalize(void *userdata) {
  mpv_wakeup_t *w = userdata;
  // libmpv holds wakeup_lock for both the callback and the setter, so no thread
  // is inside mpv_wakeup_cb once this returns.
  w->clear_wakeup(w->ctx, NULL, NULL);
  if (w->full_teardown) {
    w->terminate(w->ctx);
  } else {
    // Async: isolate teardown must not wait on the core thread.
    const char *args[] = {"quit", NULL};
    w->quit(w->ctx, 0, args);
  }
  free(w);
}

// Normal dispose, after mpv_set_wakeup_callback(ctx, NULL, NULL).
void mpv_wakeup_free(void *userdata) { free(userdata); }
