import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:meta/meta.dart';

import '../version.dart';
import 'replay/real_web_replay_canvas_bridge.dart';
import 'replay/replay_click_filter.dart';
import 'replay/web_replay_canvas_bridge.dart';
import '../utils/internal_logger.dart';
import 'sentry_js_binding.dart';

@visibleForTesting
const String jsSdkName = 'sentry.javascript.browser.flutter';

SentryJsBinding createJsBinding() {
  return WebSentryJsBinding();
}

class WebSentryJsBinding implements SentryJsBinding {
  SentryJsClient? _client;
  JSObject? _options;
  final Map<String, String> _filenameToDebugIds = {};
  final Set<String> _debugIdsWithFilenames = {};

  int _lastKeysCount = 0;

  @visibleForTesting
  Map<String, String>? get filenameToDebugIds => _filenameToDebugIds;

  @override
  void init(Map<String, dynamic> options) {
    _setIntegrations(options, 'defaultIntegrations');
    _setIntegrations(options, 'integrations');
    final jsOptions = options.jsify() as JSObject;
    jsOptions['beforeSend'] = _beforeSend.toJS;
    jsOptions['transport'] = _makeTransport.toJS;
    _init(jsOptions);
    _client = SentryJsClient();
    _options = _client?.getOptions();
  }

  static _JsErrorEvent? _beforeSend(_JsErrorEvent event, JSAny? _) {
    (event.sdk ??= _JsSdkInfo()).name = jsSdkName.toJS;
    return event;
  }

  // Replay builds its events and envelopes from the client's SDK metadata
  // and hands them straight to the transport, bypassing `beforeSend`, so
  // they can only be attributed to the Flutter SDK there.
  static JSObject _makeTransport(JSObject options) {
    final transport = _makeFetchTransport(options);
    final send = transport['send'] as JSFunction;
    transport['send'] = ((JSAny? envelope) {
      _attributeReplayToFlutterSdk(envelope);
      return send.callAsFunction(transport, envelope);
    }).toJS;
    return transport;
  }

  static void _attributeReplayToFlutterSdk(JSAny? envelope) {
    try {
      final [header, items] = (envelope as JSArray<JSAny?>).toDart;
      final replayEvents = (items as JSArray<JSAny?>).toDart
          .map((item) => (item as JSArray<JSAny?>).toDart)
          .where(
            (item) => (item[0] as JSObject)['type'].dartify() == 'replay_event',
          )
          .map((item) => item[1] as JSObject)
          .toList();
      if (replayEvents.isEmpty) return;

      for (final event in replayEvents) {
        final sdk = event['sdk'] as JSObject? ?? JSObject();
        sdk['name'] = sdkName.toJS;
        sdk['version'] = sdkVersion.toJS;
        event['sdk'] = sdk;
      }
      (header as JSObject)['sdk'] = {
        'name': sdkName,
        'version': sdkVersion,
      }.jsify();
    } catch (error, stackTrace) {
      internalLogger.error(
        'JS SDK integration: failed to attribute the replay to the Flutter SDK',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  void updateSession({int? errors, String? status}) {
    final isolationScope = SentryJsIsolationScope();
    JSObject? currentSession = isolationScope.getSession();
    if (currentSession == null) {
      return;
    }

    if (status != null) {
      currentSession['status'] = status.toJS;
    }

    if (errors != null) {
      currentSession['errors'] = errors.toJS;
    }

    isolationScope.setSession(currentSession);
  }

  void _setIntegrations(Map<String, dynamic> options, String key) {
    final integrations = options[key];
    if (integrations is Iterable) {
      options[key] = integrations.map(_createIntegration);
    }
  }

  // Accepts either an integration name to construct (the common case) or an
  // already-constructed integration object to pass through unchanged -- the
  // latter lets callers keep a reference to an integration they need to
  // drive afterwards (see createManualReplayCanvasIntegration), which a
  // name-only list can't express.
  JSObject? _createIntegration(Object? integration) {
    if (integration is! String) {
      return integration as JSObject?;
    }
    switch (integration) {
      case SentryJsIntegrationName.globalHandlers:
        return _globalHandlersIntegration();
      case SentryJsIntegrationName.dedupe:
        return _dedupeIntegration();
      case SentryJsIntegrationName.httpContext:
        return _httpContextIntegration();
      case SentryJsIntegrationName.replay:
        return _replayIntegration(
          _ReplayOptions(
            block: <JSString>[webReplayBlockSelector.toJS].toJS,
            beforeAddRecordingEvent: _beforeAddRecordingEvent.toJS,
          ),
        );
      default:
        return null;
    }
  }

  @override
  void close() {
    final sentryProp = globalThis.getProperty('Sentry'.toJS);
    if (sentryProp != null) {
      _close();
      globalThis['Sentry'] = null;
    }
  }

  @override
  void captureEnvelope(
    List<Object> envelope,
    List<Map<String, dynamic>> events,
  ) {
    final client = _client;
    if (client == null) return;

    final sent = client.sendEnvelope(envelope.jsify());
    // Handled even without events, so a rejection (e.g. a throwing
    // beforeEnvelope listener) isn't left unhandled.
    unawaited(
      sent.toDart.then(
        (response) {
          // Dart events reach the JS SDK as raw envelopes, which skip the
          // hooks its own sendEvent() runs -- e.g. Replay turning a buffering
          // replay into a session when an error with its replay ID is sent.
          try {
            for (final event in events) {
              client.emit('afterSendEvent'.toJS, event.jsify(), response);
            }
          } catch (error, stackTrace) {
            internalLogger.error(
              'JS SDK integration: failed to emit afterSendEvent',
              error: error,
              stackTrace: stackTrace,
            );
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          internalLogger.error(
            'JS SDK integration: failed to send envelope',
            error: error,
            stackTrace: stackTrace,
          );
        },
      ),
    );
  }

  @override
  void setUser(Map<String, dynamic>? user) {
    _setUser(user.jsify());
  }

  @override
  void addBreadcrumb(Map<String, dynamic> breadcrumb) {
    _addBreadcrumb(breadcrumb.jsify());
  }

  @override
  void addReplayBreadcrumb(
    Map<String, dynamic> breadcrumb, {
    Map<String, dynamic>? hint,
  }) {
    _client?.emit(
      'beforeAddBreadcrumb'.toJS,
      breadcrumb.jsify(),
      hint?.jsify(),
    );
  }

  @override
  void clearBreadcrumbs() {
    SentryJsIsolationScope().clearBreadcrumbs();
  }

  @override
  void setContext(String key, Object? value) {
    _setContext(key.toJS, value.jsify());
  }

  @override
  void removeContext(String key) {
    _setContext(key.toJS, null);
  }

  @override
  void setExtra(String key, Object? value) {
    _setExtra(key.toJS, value.jsify());
  }

  @override
  void removeExtra(String key) {
    _setExtra(key.toJS);
  }

  @override
  void setTag(String key, String value) {
    _setTag(key.toJS, value.toJS);
  }

  @override
  void removeTag(String key) {
    _setTag(key.toJS);
  }

  @visibleForTesting
  @override
  getJsOptions() {
    return _client?.getOptions().dartify();
  }

  @override
  void startSession({bool ignoreDuration = false}) {
    _startSession({'ignoreDuration': ignoreDuration}.jsify());
  }

  @override
  void captureSession() {
    _captureSession();
  }

  @override
  Map<dynamic, dynamic>? getSession() {
    try {
      return SentryJsIsolationScope().getSession().dartify()
          as Map<dynamic, dynamic>;
    } catch (e) {
      return null;
    }
  }

  @override
  Map<String, String>? getFilenameToDebugIdMap() {
    final options = _options;
    if (options == null) {
      return null;
    }

    final debugIdMap =
        globalThis['_sentryDebugIds'].dartify() as Map<dynamic, dynamic>?;
    if (debugIdMap == null) {
      return null;
    }

    if (debugIdMap.keys.length != _lastKeysCount) {
      _buildFilenameToDebugIdMap(debugIdMap, options);
      _lastKeysCount = debugIdMap.keys.length;
    }

    return Map.unmodifiable(_filenameToDebugIds);
  }

  @override
  String? getReplayId({bool onlyIfSampled = false}) {
    try {
      final replay = _getReplay();
      final replayId = replay?.callMethod<JSString?>(
        'getReplayId'.toJS,
        onlyIfSampled.toJS,
      );
      return replayId?.toDart;
    } catch (error, stackTrace) {
      internalLogger.error(
        'JS SDK integration: failed to get the replay ID',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  @override
  bool isReplayBuffering() {
    try {
      final mode = _getReplay()?.callMethod<JSString?>('getRecordingMode'.toJS);
      return mode?.toDart == 'buffer';
    } catch (error, stackTrace) {
      internalLogger.error(
        'JS SDK integration: failed to get the replay recording mode',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  @override
  void startReplay() {
    _getReplay()?.callMethod<JSAny?>('start'.toJS);
  }

  @override
  void startReplayBuffering() {
    _getReplay()?.callMethod<JSAny?>('startBuffering'.toJS);
  }

  @override
  Future<void> stopReplay() async {
    await _getReplay()?.callMethod<JSPromise<JSAny?>>('stop'.toJS).toDart;
  }

  @override
  Future<void> flushReplay() async {
    await _getReplay()?.callMethod<JSPromise<JSAny?>>('flush'.toJS).toDart;
  }

  @override
  WebReplayCanvasIntegration createManualReplayCanvasIntegration() =>
      _replayCanvasIntegration(
        _ReplayCanvasOptions(enableManualSnapshot: true),
      );

  void _buildFilenameToDebugIdMap(
    Map<dynamic, dynamic> debugIdMap,
    JSObject options,
  ) {
    final stackParser = _stackParser(options);
    if (stackParser == null) {
      return;
    }

    for (final debugIdMapEntry in debugIdMap.entries) {
      final String stackKeyStr = debugIdMapEntry.key.toString();
      final String debugIdStr = debugIdMapEntry.value.toString();

      final debugIdHasCachedFilename = _debugIdsWithFilenames.contains(
        debugIdStr,
      );

      if (!debugIdHasCachedFilename) {
        final parsedStack =
            stackParser.callAsFunction(options, stackKeyStr.toJS).dartify()
                as List<dynamic>?;

        if (parsedStack == null) continue;

        for (final stackFrame in parsedStack) {
          final stackFrameMap = stackFrame as Map<dynamic, dynamic>;
          final filename = stackFrameMap['filename']?.toString();
          if (filename != null) {
            _filenameToDebugIds[filename] = debugIdStr;
            _debugIdsWithFilenames.add(debugIdStr);
            break;
          }
        }
      }
    }
  }

  JSFunction? _stackParser(JSObject options) {
    final parser = options['stackParser'];
    if (parser != null && parser.isA<JSFunction>()) {
      return parser as JSFunction;
    }
    return null;
  }
}

@JS('Sentry.init')
external void _init(JSAny? options);

@JS('Sentry.close')
external void _close();

@JS('Sentry.makeFetchTransport')
external JSObject _makeFetchTransport(JSObject options);

@JS('Sentry.setUser')
external void _setUser(JSAny? user);

@JS('Sentry.addBreadcrumb')
external void _addBreadcrumb(JSAny? breadcrumb);

@JS('Sentry.setContext')
external void _setContext(JSString key, JSAny? value);

@JS('Sentry.setExtra')
external void _setExtra(JSString key, [JSAny? value]);

@JS('Sentry.setTag')
external void _setTag(JSString key, [JSAny? value]);

@JS('Sentry.getIsolationScope')
@staticInterop
class SentryJsIsolationScope {
  external factory SentryJsIsolationScope();
}

extension _SentryJsIsolationScopeExtension on SentryJsIsolationScope {
  external JSObject? getSession();
  external void setSession(JSObject session);
  external void clearBreadcrumbs();
}

@JS('Sentry.getClient')
@staticInterop
class SentryJsClient {
  external factory SentryJsClient();
}

extension _SentryJsClientExtension on SentryJsClient {
  external JSPromise<JSAny?> sendEnvelope(JSAny? envelope);
  external JSObject? getOptions();
  external void emit(JSString event, JSAny? arg, [JSAny? arg2]);
}

@JS('Sentry.startSession')
external void _startSession(JSAny? context);

@JS('Sentry.captureSession')
external void _captureSession();

@JS('Sentry.getReplay')
external JSObject? _getReplay();

@JS('Sentry.globalHandlersIntegration')
external JSObject _globalHandlersIntegration();

@JS('Sentry.dedupeIntegration')
external JSObject _dedupeIntegration();

@JS('Sentry.httpContextIntegration')
external JSObject _httpContextIntegration();

// Returning null discards the event.
JSAny? _beforeAddRecordingEvent(JSAny? event) {
  // Runs for every recording event, including full DOM snapshots and canvas
  // frames, so only the small custom events (5 = rrweb `EventType.Custom`)
  // are copied into Dart.
  if (event == null || !event.isA<JSObject>()) return event;
  final type = (event as JSObject)['type'];
  if (type == null ||
      !type.isA<JSNumber>() ||
      (type as JSNumber).toDartInt != 5) {
    return event;
  }
  final dartEvent = event.dartify();
  return dartEvent is Map && isFlutterViewClickEvent(dartEvent) ? null : event;
}

@JS('Sentry.replayIntegration')
external JSObject _replayIntegration(JSAny? options);

@JS()
@anonymous
extension type _ReplayOptions._(JSObject _) implements JSObject {
  external factory _ReplayOptions({
    JSArray<JSString> block,
    JSFunction beforeAddRecordingEvent,
  });
}

@JS('Sentry.replayCanvasIntegration')
external WebReplayCanvasIntegration _replayCanvasIntegration(JSAny? options);

@JS()
@anonymous
extension type _ReplayCanvasOptions._(JSObject _) implements JSObject {
  external factory _ReplayCanvasOptions({bool enableManualSnapshot});
}

@JS('globalThis')
@internal
external JSObject get globalThis;

@JS()
extension type _JsErrorEvent._(JSObject _) implements JSObject {
  external _JsSdkInfo? get sdk;
  external set sdk(_JsSdkInfo? value);
}

@JS()
extension type _JsSdkInfo._(JSObject _) implements JSObject {
  external set name(JSString value);

  factory _JsSdkInfo() => _JsSdkInfo._(JSObject());
}
