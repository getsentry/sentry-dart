// ignore_for_file: invalid_use_of_internal_member

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
// ignore: depend_on_referenced_packages
import 'package:jni/jni.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/native/java/binding.dart' as native;
import 'package:sentry_flutter/src/native/java/sentry_native_java.dart';

import 'android_test_binding.dart' as test_native;

/// Verifies on Android that the beforeSendReplay callback replaces
/// sentry-java's masking options with Flutter's privacy options.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('createBeforeSendReplayCallback', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    tearDown(() {
      fixture.dispose();
    });

    test('replaces the options event masking options when it is not first', () {
      fixture.options.privacy.maskAllText = false;

      fixture.runCallback();

      final payload = fixture.optionsPayload();
      expect(payload['maskAllText'], isFalse);
      expect(payload['maskAllImages'], isTrue);
      expect(payload['maskAssetImages'], isFalse);
      expect(payload.keys, isNot(contains('maskedViewClasses')));
      expect(payload.keys, isNot(contains('unmaskedViewClasses')));
    }, skip: !Platform.isAndroid);

    test('leaves the options event of a later segment unchanged', () {
      fixture.runCallback(segmentId: 1);

      final payload = fixture.optionsPayload();
      expect(payload.keys, isNot(contains('maskAssetImages')));
      expect(payload.keys, contains('maskedViewClasses'));
    }, skip: !Platform.isAndroid);
  });
}

class Fixture {
  final options = SentryFlutterOptions(
    dsn: 'https://abc@def.ingest.sentry.io/1234567',
  );

  final _nativeOptions = native.SentryOptions();
  late final _optionsEvent = native.RRWebOptionsEvent.new$1(_nativeOptions);

  /// Runs the callback on a recording whose options event comes after
  /// another event, as sentry-java orders it.
  void runCallback({int segmentId = 0}) {
    final otherEvent = test_native.RRWebSpanEvent();
    final events = JArrayList<native.RRWebEvent?>()
      ..add(otherEvent as native.RRWebEvent)
      ..add(_optionsEvent);
    final recording = native.ReplayRecording()..payload = events;
    final hint = native.Hint()..replayRecording = recording;
    final replayEvent = native.SentryReplayEvent()..segmentId = segmentId;
    final callback = createBeforeSendReplayCallback(options);
    try {
      callback.execute(replayEvent, hint)?.release();
    } finally {
      callback.release();
      replayEvent.release();
      hint.release();
      recording.release();
      events.release();
      otherEvent.release();
    }
  }

  Map<String, Object?> optionsPayload() {
    final payload = _optionsEvent.optionsPayload;
    try {
      return {
        for (final entry in payload.asDart().entries)
          entry.key!.toDartString(releaseOriginal: true): _toDart(entry.value),
      };
    } finally {
      payload.release();
    }
  }

  void dispose() {
    _optionsEvent.release();
    _nativeOptions.release();
  }
}

Object? _toDart(JObject? object) {
  if (object == null) return null;
  if (object.isA(JBoolean.type)) {
    return object.as(JBoolean.type, releaseOriginal: true).toDartBool();
  }
  return object.toString();
}
