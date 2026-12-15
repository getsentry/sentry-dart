import 'package:meta/meta.dart';
import 'package:stack_trace/stack_trace.dart';

import 'browser_stack_trace_parser.dart';
import 'origin.dart';
import 'vm_frame_parser.dart';
import '../protocol.dart';
import '../sentry_options.dart';
import '../utils/stacktrace_utils.dart';
import '../utils/internal_logger.dart';

/// converts [StackTrace] to [SentryStackFrame]s
class SentryStackTraceFactory {
  final SentryOptions _options;

  // Bound backtracking in package:stack_trace's per-frame regexes (#4188).
  static const _maxFrameLength = 1024;
  static const _oversizedFrame = '<oversized>';

  // Consume each whitespace run once, including blank lines before a header.
  static final _lineStart = RegExp(r'^\s*(\S)?', multiLine: true);
  static final _webFriendlyFrame = RegExp(
    r'^[^\s<]\S*( \d+(:\d+)?)?[ \t]+\S+$',
    multiLine: true,
  );
  static final _numberedFrameRegex = RegExp(r'^#\d+\s');
  static final _vmGapRegex = RegExp(
    r'^<asynchronous suspension>\n?$',
    multiLine: true,
  );
  static const _friendlyGap =
      '===== asynchronous gap ===========================\n';
  // Like the friendly format marker in package:stack_trace, with line
  // terminators also accepted as whitespace before the member.
  static final _friendlyFrameRegex = RegExp(
    r'^[^\s<]\S*( \d+(:\d+)?)?[ \t\r\u2028\u2029]+\S+$',
    multiLine: true,
  );
  static final _possibleBrowserMarker = RegExp(r'[@\t\r\u2028\u2029]');
  static final _lineTerminatorRegex = RegExp(r'[\r\u2028\u2029]');
  static final _baseAddrRegex = RegExp(r'isolate_dso_base[:=] *([A-Fa-f0-9]+)');
  static final SentryStackFrame _asynchronousGapFrameJson = SentryStackFrame(
    absPath: '<asynchronous suspension>',
  );

  SentryStackTraceFactory(this._options);

  /// returns the [SentryStackFrame] list from a stackTrace ([StackTrace] or [String])
  @Deprecated('Use parse() instead')
  List<SentryStackFrame> getStackFrames(dynamic stackTrace) {
    return parse(stackTrace).frames;
  }

  SentryStackTrace parse(dynamic stackTrace, {bool? removeSentryFrames}) {
    final parsed = _parseStackTrace(stackTrace);
    final frames = <SentryStackFrame>[];
    var onlyAsyncGap = true;

    for (var t = 0; t < parsed.traces.length; t += 1) {
      final trace = parsed.traces[t];

      // NOTE: We want to keep the Sentry frames for SDK crash detection
      // this does not affect grouping since they're not marked as inApp
      // only exception if there was no stack trace, we remove them
      for (final frame in trace.frames) {
        var stackTraceFrame = encodeStackTraceFrame(frame);

        if (stackTraceFrame != null) {
          if (removeSentryFrames == true &&
              (stackTraceFrame.package == 'sentry' ||
                  stackTraceFrame.package == 'sentry_flutter')) {
            continue;
          }
          frames.add(stackTraceFrame);
          onlyAsyncGap = false;
        }
      }

      // fill asynchronous gap
      if (t < parsed.traces.length - 1) {
        frames.add(_asynchronousGapFrameJson);
      }
    }

    return SentryStackTrace(
      frames: onlyAsyncGap ? [] : frames.reversed.toList(),
      baseAddr: parsed.baseAddr,
      buildId: parsed.buildId,
    );
  }

  _StackInfo _parseStackTrace(dynamic stackTrace) {
    if (stackTrace is Chain) {
      return _StackInfo(stackTrace.traces);
    } else if (stackTrace is Trace) {
      return _StackInfo([stackTrace]);
    }

    // We need to convert to string and split the headers manually, otherwise
    // they end up in the final stack trace as "unparsed" lines.
    // Note: [Chain.forTrace] would call [stackTrace.toString()] too.
    if (stackTrace is StackTrace) {
      stackTrace = stackTrace.toString();
    }

    if (stackTrace is String) {
      // Remove headers (everything before the first line starting with '#').
      // *** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***
      // pid: 19226, tid: 6103134208, name io.flutter.ui
      // os: macos arch: arm64 comp: no sim: no
      // build_id: 'bca64abfdfcc84d231bb8f1ccdbfbd8d'
      // isolate_dso_base: 10fa20000, vm_dso_base: 10fa20000
      // isolate_instructions: 10fa27070, vm_instructions: 10fa21e20
      //     #00 abs 000000723d6346d7 _kDartIsolateSnapshotInstructions+0x1e26d7
      //     #01 abs 000000723d637527 _kDartIsolateSnapshotInstructions+0x1e5527

      final info = _StackInfo(_parseTraces(stackTrace));
      info.buildId = buildIdRegex.firstMatch(stackTrace)?.group(1);
      info.baseAddr = _baseAddrRegex.firstMatch(stackTrace)?.group(1);
      if (info.baseAddr != null) {
        info.baseAddr = '0x${info.baseAddr}';
      }
      return info;
    }
    return _StackInfo([]);
  }

  List<Trace> _parseTraces(String raw) {
    if (raw.contains('#')) {
      for (final line in _lineStart.allMatches(raw)) {
        if (line.group(1) == '#') {
          raw = raw.substring(line.start);
          break;
        }
      }
    }
    if (raw.length > _maxFrameLength) {
      final lines = raw.split('\n');
      if (lines.any((line) => line.length > _maxFrameLength)) {
        // Keep long Dart identifiers on the native parsers. Leading spaces
        // distinguish an anonymous V8 frame from a friendly Dart frame.
        if (!_options.platform.isWeb && !_possibleBrowserMarker.hasMatch(raw)) {
          final dartLines = raw.trimRight().split('\n');
          if (dartLines.every(_numberedFrameRegex.hasMatch)) {
            return [_parseVmTrace(dartLines)];
          }
          if (dartLines.every(_friendlyFrameRegex.hasMatch)) {
            return [_parseFriendlyTrace(dartLines)];
          }
        }
        raw = lines.map(_limitFrame).join('\n');
      }
    }
    if (_options.platform.isWeb) return _parseWebTraces(raw);

    final text = raw.replaceAll('\r\n', '\n');
    final lines = text.trim().split('\n');
    // Numbered lines ending in ')' cannot be V8 or Safari locations. A tab
    // or '@' can still introduce JSCore or Firefox eval inside a VM frame,
    // and a non-LF line break can hide another browser frame on the same line.
    if (lines.every((line) => line.startsWith('#') && line.endsWith(')')) &&
        !_possibleBrowserMarker.hasMatch(text)) {
      return [_parseVmTrace(lines)];
    }
    if (_vmGapRegex.hasMatch(raw)) {
      // Chain.parse discards empty segments before trimming them. A trailing
      // CRLF therefore leaves an empty trace that represents the final gap.
      return [
        for (final segment in raw.split(_vmGapRegex))
          if (segment.isNotEmpty)
            _parseVmTrace(segment.trim().replaceAll('\r\n', '\n').split('\n')),
      ];
    }
    if (text.contains(_friendlyGap)) {
      // Chain.parse only recognizes LF gaps. A gap found after CRLF
      // normalization can separate a friendly trace from a browser trace.
      final checkBrowserFrames = !raw.contains(_friendlyGap);
      final segments = text.split(_friendlyGap);
      final firstV8 = checkBrowserFrames ? segments.indexWhere(hasV8Frame) : -1;
      final traces = <Trace>[];
      for (final (index, segment) in segments.indexed) {
        // Match Trace.parseV8: everything before the first frame is a header.
        if (index < firstV8) continue;
        if (checkBrowserFrames) {
          // V8 and JavaScriptCore use leading whitespace to identify frames.
          final browserTrace = tryParseBrowserStackTrace(
            segment.trimRight(),
            isAsyncSegment: true,
          );
          if (browserTrace != null) {
            traces.add(browserTrace);
            continue;
          }
        }
        traces.add(_parseFriendlyTrace(segment.trim().split('\n')));
      }
      return traces;
    }
    final browserTrace = tryParseBrowserStackTrace(raw);
    if (browserTrace != null) return [browserTrace];

    if (lines.any(_friendlyFrameRegex.hasMatch)) {
      return [_parseFriendlyTrace(lines)];
    }
    return [_parseVmTrace(lines)];
  }

  String _limitFrame(String line) {
    if (line.length <= _maxFrameLength) return line;
    // Preserve header detection without exposing raw paths or URLs.
    if (hasV8Frame(line)) return '    at $_oversizedFrame';
    if (line.startsWith('\tat ')) return '\tat $_oversizedFrame';
    return _oversizedFrame;
  }

  List<Trace> _parseWebTraces(String text) {
    // Chain.parse handles explicit async gaps before it probes browser formats.
    // Use the original text so CRLF and blank frames keep their web semantics.
    if (_vmGapRegex.hasMatch(text) || text.contains(_friendlyGap)) {
      return Chain.parse(text).traces;
    }
    final browserTrace = tryParseBrowserStackTrace(text);
    if (browserTrace != null) return [browserTrace];
    if (_webFriendlyFrame.hasMatch(text)) return [Trace.parseFriendly(text)];
    return [_parseVmTrace(text.trim().split('\n'))];
  }

  Trace _parseVmTrace(List<String> lines) {
    // Match Trace.parseVM's handling of a truncated final ".dart" line.
    if (lines.last.endsWith('.da')) lines.removeLast();
    return Trace(lines.where((line) => line.isNotEmpty).map(parseVmFrame));
  }

  Trace _parseFriendlyTrace(List<String> lines) {
    if (lines.length == 1 && lines.single.isEmpty) return Trace(const []);
    return Trace(
      lines.where((line) => !line.startsWith('=====')).map(_parseFriendlyFrame),
    );
  }

  Frame _parseFriendlyFrame(String line) {
    // Mixed stacks need both parsers so neither format exposes a raw file URI.
    if (_numberedFrameRegex.hasMatch(line)) return parseVmFrame(line);
    if (line.length > _maxFrameLength) {
      // For a long identifier, parse just the location and start of the member.
      if (line.lastIndexOf(' ') >= _maxFrameLength - 1) {
        return UnparsedFrame(_oversizedFrame);
      }
      final prefix = line.substring(0, _maxFrameLength);
      final parsed = Frame.parseFriendly(prefix);
      if (parsed is UnparsedFrame) return UnparsedFrame(_oversizedFrame);
      final member = line.substring(prefix.length - parsed.member!.length);
      return Frame(parsed.uri, parsed.line, parsed.column, member);
    }
    if (!_lineTerminatorRegex.hasMatch(line)) return Frame.parseFriendly(line);

    // A tab keeps the separator one code unit wide and cannot introduce a
    // line number (that requires a space). The upstream regex can then match
    // the member without backtracking across a line terminator.
    final singleLine = line.replaceAll(_lineTerminatorRegex, '\t');
    final parsed = Frame.parseFriendly(singleLine);
    if (parsed is UnparsedFrame) return UnparsedFrame(line);

    // The first member character may be any non-digit, even a terminator.
    // The remainder must fit on one line. Keep the original member spelling.
    final memberStart = line.length - parsed.member!.length;
    final terminator = line.indexOf(_lineTerminatorRegex, memberStart + 1);
    if (terminator != -1) {
      // A mixed line ending can leave a trailing CR or Unicode separator.
      if (terminator < line.trimRight().length) return UnparsedFrame(line);
      line = line.substring(0, terminator);
    }
    return Frame(
      parsed.uri,
      parsed.line,
      parsed.column,
      line.substring(memberStart),
    );
  }

  /// converts [Frame] to [SentryStackFrame]
  @visibleForTesting
  SentryStackFrame? encodeStackTraceFrame(Frame frame) {
    final member = frame.member;

    if (frame is UnparsedFrame && member != null) {
      // if --split-debug-info is enabled, that's what we see:
      //     #00 abs 000000723d6346d7 _kDartIsolateSnapshotInstructions+0x1e26d7

      // we are only interested on the #01, 02... items which contains the 'abs' addresses.
      final match = absRegex.firstMatch(member);
      if (match != null) {
        return SentryStackFrame(
          instructionAddr: '0x${match.group(1)!}',
          // 'native' triggers the [LoadImageListIntegration] and server-side symbolication
          platform: 'native',
        );
      }

      // We shouldn't get here. If we do, it means there's likely an issue in
      // the parsing so let's fall back and post a stack trace as is, so that at
      // least we get an indication something's wrong and are able to fix it.
      internalLogger.debug(() => "Failed to parse stack frame: $member");
    }

    final platform = _options.platform.isWeb ? 'javascript' : 'dart';
    final fileName = frame.uri.pathSegments.isNotEmpty
        ? frame.uri.pathSegments.last
        : null;
    final abs = '$eventOrigin${_absolutePathForCrashReport(frame)}';

    final includeModule =
        frame.package != null && _options.includeModuleInStackTrace;

    var sentryStackFrame = SentryStackFrame(
      absPath: abs,
      function: member,
      // https://docs.sentry.io/development/sdk-dev/features/#in-app-frames
      inApp: _isInApp(frame),
      fileName: fileName,
      package: frame.package,
      platform: platform,
      module: includeModule
          ? frame.uri.pathSegments
                .sublist(0, frame.uri.pathSegments.length - 1)
                .join('/')
          : null,
    );

    final line = frame.line;
    if (line != null && line >= 0) {
      sentryStackFrame.lineNo = frame.line;
    }

    final column = frame.column;
    if (column != null && column >= 0) {
      sentryStackFrame.colNo = frame.column;
    }
    return sentryStackFrame;
  }

  /// A stack frame's code path may be one of "file:", "dart:" and "package:".
  ///
  /// Absolute file paths may contain personally identifiable information, and
  /// therefore are stripped to only send the base file name. For example,
  /// "/foo/bar/baz.dart" is reported as "baz.dart".
  ///
  /// "dart:" and "package:" imports are always relative and are OK to send in
  /// full.
  String _absolutePathForCrashReport(Frame frame) {
    if (frame.uri.scheme != 'dart' &&
        frame.uri.scheme != 'package' &&
        frame.uri.pathSegments.isNotEmpty) {
      return frame.uri.pathSegments.last;
    }

    return frame.uri.toString();
  }

  /// whether this frame comes from the app and not from Dart core or 3rd party librairies
  bool _isInApp(Frame frame) {
    final scheme = frame.uri.scheme;

    if (scheme.isEmpty) {
      // Early bail out.
      return _options.considerInAppFramesByDefault;
    }
    // The following code depends on the scheme being set.

    final package = frame.package;
    if (package != null) {
      if (_options.inAppIncludes.contains(package)) {
        return true;
      }

      if (_options.inAppExcludes.contains(package)) {
        return false;
      }
    }

    if (frame.isCore) {
      // This is a Dart frame
      return false;
    }

    if (frame.package == 'flutter') {
      // This is a Flutter frame
      return false;
    }

    return _options.considerInAppFramesByDefault;
  }
}

class _StackInfo {
  String? baseAddr;
  String? buildId;
  final List<Trace> traces;

  _StackInfo(this.traces);
}
