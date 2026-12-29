import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';

class _FakeNativePlayer implements NativePlayer {
  @override
  bool disposed = false;

  Future<void> Function(String property, String value)? onSetProperty;

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (disposed) {
      throw AssertionError('[Player] has been disposed');
    }
    await onSetProperty?.call(property, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  _FakePlayer(this._platform);

  final _FakeNativePlayer _platform;
  final videoParamsController = StreamController<VideoParams>.broadcast();

  @override
  final PlayerState state = const PlayerState(position: Duration(seconds: 3));

  @override
  late final PlayerStream stream = _FakePlayerStream(videoParamsController.stream);

  @override
  PlatformPlayer? get platform => _platform;

  @override
  Future<int> get handle async => 42;

  Future<void> Function(Duration duration)? onSeek;

  @override
  Future<void> seek(Duration duration) async {
    if (onSeek != null) {
      return onSeek!(duration);
    }
    if (_platform.disposed) {
      throw AssertionError('[Player] has been disposed');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayerStream implements PlayerStream {
  _FakePlayerStream(this.videoParams);

  @override
  final Stream<VideoParams> videoParams;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.alexmercerind/media_kit_video');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('widListener does not throw when player is disposed mid-setProperties', () async {
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    final controller = AndroidVideoController.forTest(
      player,
      const VideoControllerConfiguration(vo: 'gpu'),
    );

    final pauseAtWid = Completer<void>();
    final resumeWid = Completer<void>();
    native.onSetProperty = (key, value) async {
      if (key == 'wid') {
        pauseAtWid.complete();
        await resumeWid.future;
      }
    };

    final listenerFuture = controller.widListener();
    await pauseAtWid.future;

    native.disposed = true;
    await controller.disposeForTest();
    resumeWid.complete();

    await expectLater(listenerFuture, completes);
    await player.videoParamsController.close();
  });

  test('widListener swallows disposed AssertionError from seek racing with dispose', () async {
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    final controller = AndroidVideoController.forTest(
      player,
      const VideoControllerConfiguration(vo: 'gpu'),
    );

    final seekStarted = Completer<void>();
    final releaseSeek = Completer<void>();
    player.onSeek = (_) async {
      seekStarted.complete();
      await releaseSeek.future;
      // Mirrors NativePlayer.seek acquiring the player lock after dispose set disposed = true.
      if (native.disposed) {
        throw AssertionError('[Player] has been disposed');
      }
    };

    final listenerFuture = controller.widListener();
    await seekStarted.future;

    native.disposed = true;
    await controller.disposeForTest();
    releaseSeek.complete();

    await expectLater(listenerFuture, completes);
    await player.videoParamsController.close();
  });

  test('widListener rethrows unrelated AssertionError when player is not disposed', () async {
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    final controller = AndroidVideoController.forTest(
      player,
      const VideoControllerConfiguration(vo: 'gpu'),
    );

    player.onSeek = (_) async {
      throw AssertionError('unexpected');
    };

    await expectLater(
      controller.widListener(),
      throwsA(isA<AssertionError>()),
    );

    native.disposed = true;
    await controller.disposeForTest();
    await player.videoParamsController.close();
  });

  test('videoParams listener ignores events completing after dispose', () async {
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    final controller = AndroidVideoController.forTest(
      player,
      const VideoControllerConfiguration(vo: 'gpu'),
    );

    final setSizeStarted = Completer<void>();
    final resumeSetSize = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'VideoOutputManager.SetSurfaceSize') {
        setSizeStarted.complete();
        await resumeSetSize.future;
      }
      return null;
    });

    player.videoParamsController.add(const VideoParams(dw: 640, dh: 480, rotate: 0));
    await setSizeStarted.future;

    native.disposed = true;
    await controller.disposeForTest();
    resumeSetSize.complete();

    // Drain the controller lock so any post-dispose rect mutation would surface here.
    await controller.lock.synchronized(() async {});
    await player.videoParamsController.close();
  });
}
