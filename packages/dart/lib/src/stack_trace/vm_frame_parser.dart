import 'package:meta/meta.dart';
import 'package:stack_trace/stack_trace.dart';

final _framePrefixRegex = RegExp(r'^#\d+\s+');
final _lineTerminatorRegex = RegExp(r'[\n\r\u2028\u2029]');
const _anonymousClosure = '<anonymous closure>';
const _asyncBody = '_async_body';
const _locationSeparator = ' (';

/// Parses a Dart VM stack frame like [Frame.parseVM], but in linear time.
///
/// [Frame.parseVM] matches `^#\d+\s+(\S.*) \((.+?)((?::\d+){0,2})\)$` and then
/// rewrites the member with a second regex. Both backtrack quadratically on
/// lines that aren't VM frames, which can block the isolate for seconds
/// (https://github.com/getsentry/sentry-dart/issues/4188). This scans the line
/// instead and returns the same frames.
@internal
Frame parseVmFrame(String frame) {
  // The VM folds repeated frames into "...".
  if (frame == '...') {
    return Frame(Uri(), null, null, '...');
  }
  try {
    return _tryParseVmFrame(frame) ?? UnparsedFrame(frame);
  } on FormatException {
    // A malformed URI or an out-of-range source position leaves the line raw.
    return UnparsedFrame(frame);
  }
}

Frame? _tryParseVmFrame(String frame) {
  final memberStart = _framePrefixRegex.matchAsPrefix(frame)?.end;
  if (memberStart == null || !frame.endsWith(')')) {
    return null;
  }
  // The regex's `.` never matches a line terminator.
  if (frame.indexOf(_lineTerminatorRegex, memberStart) != -1) {
    return null;
  }

  // The greedy member runs up to the last " (" that still leaves a non-empty
  // location before the closing ")".
  final locationEnd = frame.length - 1;
  final lastSeparatorStart = locationEnd - _locationSeparator.length - 1;
  if (lastSeparatorStart <= memberStart) {
    return null;
  }
  final separator = frame.lastIndexOf(_locationSeparator, lastSeparatorStart);
  if (separator <= memberStart) {
    return null;
  }

  // The lazy location gives up to two trailing ":<digits>" groups to the line
  // and column, as long as something is left for the URI.
  final uriStart = separator + _locationSeparator.length;
  var uriEnd = locationEnd;
  int? line;
  int? column;
  while (column == null) {
    var digitsStart = uriEnd;
    while (digitsStart > uriStart &&
        _isDigit(frame.codeUnitAt(digitsStart - 1))) {
      digitsStart--;
    }
    final colon = digitsStart - 1;
    if (digitsStart == uriEnd ||
        colon <= uriStart ||
        frame.codeUnitAt(colon) != 0x3A /* : */ ) {
      break;
    }
    // With one number we have a line. A second number to its left makes
    // the previously read number the column.
    column = line;
    line = int.parse(frame.substring(digitsStart, uriEnd));
    uriEnd = colon;
  }

  final member = _normalizeMember(frame.substring(memberStart, separator));
  final location = frame.substring(uriStart, uriEnd);
  final uri = location.startsWith('<data:')
      ? Uri.dataFromString('')
      : Uri.parse(location);
  return Frame(uri, line, column, member);
}

bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

String _normalizeMember(String member) {
  if (member.contains('$_asyncBody>')) {
    member = _replaceAsyncBodies(member);
  }
  return member.replaceAll(_anonymousClosure, '<fn>');
}

/// Replaces every `<(<anonymous closure>|[^>]+)_async_body>` with `<async>`.
String _replaceAsyncBodies(String member) {
  const closureBody = '$_anonymousClosure$_asyncBody>';
  final buffer = StringBuffer();
  var copiedUntil = 0;
  var nextClosingBracket = -1;
  var index = 0;
  while (index < member.length) {
    if (member.codeUnitAt(index) != 0x3C /* < */ ) {
      index++;
      continue;
    }
    int? matchEnd;
    if (member.startsWith(closureBody, index + 1)) {
      matchEnd = index + 1 + closureBody.length;
    } else {
      // Only looks ahead from where the previous search stopped, which keeps
      // the scan linear for runs of "<".
      if (nextClosingBracket <= index) {
        nextClosingBracket = member.indexOf('>', index + 1);
      }
      if (nextClosingBracket == -1) {
        break;
      }
      // "[^>]+" needs at least one character between "<" and "_async_body>".
      final bodyStart = nextClosingBracket - _asyncBody.length;
      if (bodyStart >= index + 2 && member.startsWith(_asyncBody, bodyStart)) {
        matchEnd = nextClosingBracket + 1;
      }
    }
    if (matchEnd == null) {
      index++;
      continue;
    }
    buffer
      ..write(member.substring(copiedUntil, index))
      ..write('<async>');
    copiedUntil = index = matchEnd;
  }
  if (copiedUntil == 0) {
    return member;
  }
  buffer.write(member.substring(copiedUntil));
  return buffer.toString();
}
