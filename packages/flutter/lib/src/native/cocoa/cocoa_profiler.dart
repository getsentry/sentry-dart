import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import '../../profiling/native_profiler.dart';
import '../../utils/internal_logger.dart';

/// Synchronous class methods on SentryFlutterProfiler.swift. Resolve all
/// selectors before installing the profiler so a missing plugin is harmless.
@internal
final class CocoaProfiler implements NativeProfiler {
  final Pointer<Void> _class;
  final Pointer<Void> _start;
  final Pointer<Void> _stop;
  final Pointer<Void> _copyId;

  CocoaProfiler._(this._class, this._start, this._stop, this._copyId);

  static CocoaProfiler? tryLoad() {
    if (!Platform.isIOS && !Platform.isMacOS) return null;
    return using((arena) {
      final cls = _lookUpClass(
        'SentryFlutterProfiler'.toNativeUtf8(allocator: arena),
      );
      if (cls == nullptr) {
        internalLogger.warning('SentryFlutterProfiler is unavailable.');
        return null;
      }
      Pointer<Void> selector(String name) =>
          _registerName(name.toNativeUtf8(allocator: arena));
      final start = selector('start');
      final stop = selector('stop');
      final copyId = selector('copyProfilerId');
      for (final method in [start, stop, copyId]) {
        if (_getClassMethod(cls, method) == nullptr) {
          internalLogger.warning('Incomplete Cocoa profiler binding.');
          return null;
        }
      }
      return CocoaProfiler._(cls, start, stop, copyId);
    });
  }

  @override
  void start() => _sendVoid(_class, _start);

  @override
  void stop() => _sendVoid(_class, _stop);

  @override
  String? get currentProfilerId {
    final id = _sendCopyId(_class, _copyId);
    if (id == nullptr) return null;
    try {
      return id.toDartString();
    } finally {
      malloc.free(id);
    }
  }
}

@Native<Pointer<Void> Function(Pointer<Utf8>)>(symbol: 'objc_lookUpClass')
external Pointer<Void> _lookUpClass(Pointer<Utf8> name);

@Native<Pointer<Void> Function(Pointer<Utf8>)>(symbol: 'sel_registerName')
external Pointer<Void> _registerName(Pointer<Utf8> name);

@Native<Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>(
  symbol: 'class_getClassMethod',
)
external Pointer<Void> _getClassMethod(
  Pointer<Void> cls,
  Pointer<Void> selector,
);

// objc_msgSend must use the exact return type of each method.
@Native<Void Function(Pointer<Void>, Pointer<Void>)>(symbol: 'objc_msgSend')
external void _sendVoid(Pointer<Void> cls, Pointer<Void> selector);

@Native<Pointer<Utf8> Function(Pointer<Void>, Pointer<Void>)>(
  symbol: 'objc_msgSend',
)
external Pointer<Utf8> _sendCopyId(Pointer<Void> cls, Pointer<Void> selector);
