/// This file is a part of media_kit (https://github.com/media-kit/media-kit).
///
/// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
/// All rights reserved.
/// Use of this source code is governed by MIT license that can be found in the LICENSE file.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:media_kit/src/player/native/core/native_library.dart';

/// {@template wakeup_port}
///
/// WakeupPort
/// ----------
/// Delivers libmpv's wakeup callback through a Dart port instead of a
/// `NativeCallable.listener`, and stops any player the isolate leaves behind.
///
/// Flutter tears an isolate down without running `Player.dispose()`. The
/// runtime deletes every `NativeCallable` trampoline at shutdown while libmpv
/// keeps calling its wakeup callback, which is fatal ("Callback invoked after
/// it has been deleted", media-kit #1477). The `media_kit_wakeup_port` shim is
/// plain C that posts the handle address to a port; a post to a closed port is
/// a no-op. Apps opt in by depending on that package; where its library is not
/// shipped (desktop) this returns `null` and [InitializerNativeCallable] keeps
/// the trampoline.
///
/// The same teardown gap leaks the player. A [NativeFinalizer] per player runs
/// the shim's `mpv_wakeup_finalize`: it clears the wakeup callback in libmpv
/// and then either calls `mpv_terminate_destroy` (Android, where media_kit_video
/// has no render context, so nothing is left behind) or only asks the core to
/// `quit`, which releases the decoders and audio output but parks its thread
/// until the process exits. iOS takes the second path because mpv aborts if a
/// `VideoController`'s render context is still alive, and Flutter frees the
/// plugins only after the Dart isolate is gone. A normal dispose detaches the
/// finalizer.
///
/// {@endtemplate}
class WakeupPort {
  WakeupPort._(this._onWakeup) {
    _port = RawReceivePort((address) => _onWakeup(address as int));
  }

  /// `null` where the app does not ship the `media_kit_wakeup_port` shim.
  static WakeupPort? maybeCreate(void Function(int ctx) onWakeup) =>
      (Platform.isAndroid || Platform.isIOS) ? WakeupPort._(onWakeup) : null;

  /// `mpv_terminate_destroy` is only safe without a render context. See the
  /// class comment.
  static final _fullTeardown = Platform.isAndroid ? 1 : 0;

  static final DynamicLibrary _lib = DynamicLibrary.open(
    Platform.isIOS
        ? 'media_kit_wakeup_port.framework/media_kit_wakeup_port'
        : 'libmedia_kit_wakeup_port.so',
  );
  static final _new = _lib.lookupFunction<
      Pointer<Void> Function(Int64, Pointer<Void>, Pointer<Void>, Pointer<Void>,
          Pointer<Void>, Pointer<Void>, Int32),
      Pointer<Void> Function(int, Pointer<Void>, Pointer<Void>, Pointer<Void>,
          Pointer<Void>, Pointer<Void>, int)>('mpv_wakeup_new');
  static final _free = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('mpv_wakeup_free');
  static final _nativeFunction =
      _lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
          'mpv_wakeup_fn')();
  static final _finalize =
      _lib.lookup<NativeFunction<Void Function(Pointer<Void>)>>(
          'mpv_wakeup_finalize');
  static final _finalizer = NativeFinalizer(_finalize);

  static final _mpv = DynamicLibrary.open(NativeLibrary.path);
  static final _setWakeupCallback = _mpv
      .lookup<NativeFunction<Void Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)>>(
          'mpv_set_wakeup_callback');
  static final _commandAsync = _mpv.lookup<
          NativeFunction<Int32 Function(Pointer<Void>, Uint64, Pointer<Void>)>>(
      'mpv_command_async');
  static final _terminateDestroy = _mpv.lookup<
      NativeFunction<Void Function(Pointer<Void>)>>('mpv_terminate_destroy');

  final void Function(int ctx) _onWakeup;
  late final RawReceivePort _port;
  final _attachments = <int, _Attachment>{};

  /// Native `void (*)(void *)` for `mpv_set_wakeup_callback`.
  static Pointer<Void> get nativeFunction => _nativeFunction;

  /// Userdata that makes the wakeup for the handle at [ctx] reach this port.
  Pointer<Void> userdata(int ctx) =>
      (_attachments[ctx] ??= _attach(ctx)).userdata;

  /// Releases the userdata for [ctx]. Only after clearing the callback in libmpv.
  void free(int ctx) {
    final attachment = _attachments.remove(ctx);
    if (attachment != null) {
      _finalizer.detach(attachment);
      _free(attachment.userdata);
    }
  }

  _Attachment _attach(int ctx) {
    final attachment = _Attachment(
      _new(
        _port.sendPort.nativePort,
        Pointer.fromAddress(ctx),
        NativeApi.postCObject.cast(),
        _setWakeupCallback.cast(),
        _commandAsync.cast(),
        _terminateDestroy.cast(),
        _fullTeardown,
      ),
    );
    _finalizer.attach(attachment, attachment.userdata, detach: attachment);
    return attachment;
  }
}

/// GC anchor for the finalizer; only [WakeupPort]'s map holds it.
class _Attachment implements Finalizable {
  _Attachment(this.userdata);

  final Pointer<Void> userdata;
}
