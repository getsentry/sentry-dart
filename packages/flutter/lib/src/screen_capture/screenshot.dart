import 'dart:async';
import 'dart:developer';
import 'dart:ui';
// ignore: unnecessary_import
import 'package:meta/meta.dart';

import 'package:flutter/foundation.dart';

@internal
class Screenshot {
  final Image _image;
  final DateTime timestamp;
  final Flow flow;
  Future<ByteData>? _rawRgbaData;
  Future<ByteData>? _pngData;
  bool _disposed = false;

  Screenshot(this._image, this.timestamp, this.flow);
  Screenshot._cloned(
    this._image,
    this.timestamp,
    this.flow,
    this._rawRgbaData,
    this._pngData,
  );

  int get width => _image.width;
  int get height => _image.height;

  Future<ByteData> get rawRgbaData {
    _rawRgbaData ??= _encode(ImageByteFormat.rawRgba);
    return _rawRgbaData!;
  }

  Future<ByteData> get pngData {
    _pngData ??= _encode(ImageByteFormat.png);
    return _pngData!;
  }

  Future<ByteData> _encode(ImageByteFormat format) async {
    Timeline.startSync('Sentry::screenshotTo${format.name}', flow: flow);
    final result = await _image
        .toByteData(format: format)
        .then((data) => data!);
    Timeline.finishSync();
    return result;
  }

  Screenshot clone() {
    assert(!_disposed, 'Cannot clone a disposed screenshot');
    return Screenshot._cloned(
      _image.clone(),
      timestamp,
      flow,
      _rawRgbaData,
      _pngData,
    );
  }

  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _image.dispose();
      _rawRgbaData = null;
      _pngData = null;
    }
  }
}
