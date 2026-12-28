import 'package:meta/meta.dart';
import 'package:stack_trace/stack_trace.dart';

final _v8Frame = RegExp(r'(?:^|\n) {3,4}at ');
final _lineBreak = RegExp(r'[\r\n\u2028\u2029]');
final _sourcePosition = RegExp(r':\d*$');
final _whitespace = RegExp(r'\s');
const _memberChars = r'[.0-9A-Za-z_$/<]';
final _memberWithArguments = RegExp('^$_memberChars*[(]');
final _endOfArguments = RegExp('[)]$_memberChars*@');
final _evalOrigin = RegExp(r'(?:^|\s)[^\s@]*@\S+ line \d+ >');
final _evalPosition = RegExp(r' (?:Function|eval):\d+:\d+');

@internal
bool hasV8Frame(String text) => _v8Frame.hasMatch(text);

/// Dispatches to the same browser parsers as [Trace.parse] without running
/// its backtracking Firefox/Safari format detector on arbitrary stack strings.
@internal
Trace? tryParseBrowserStackTrace(String text, {bool isAsyncSegment = false}) {
  if (hasV8Frame(text)) {
    // Before stack_trace 1.12.2, parseV8 skipped the first line as a header.
    // A split segment can start directly with a frame, so give it a blank header.
    final trace = Trace.parseV8(isAsyncSegment ? '\n$text' : text);
    if (trace.frames.isNotEmpty) return trace;
  }
  if (text.contains('\tat ')) return Trace.parseJSCore(text);
  if (text.contains(':') && text.split(_lineBreak).any(_isFirefoxFrame)) {
    return Trace.parseFirefox(text);
  }
  return null;
}

bool _isFirefoxFrame(String line) {
  if (_sourcePosition.hasMatch(line)) {
    final lastSpace = line.lastIndexOf(_whitespace);
    // Safari allows a bare URL. Firefox also allows spaces inside a member's
    // arguments. All such spaces must fit between the first opening '(' and
    // a closing ')' followed by the remaining member name and '@'.
    if (lastSpace == -1 ||
        (_memberWithArguments.hasMatch(line) &&
            line.indexOf(_endOfArguments, lastSpace + 1) != -1)) {
      return true;
    }
  }

  if (!line.contains(' line ')) return false;
  final origin = _evalOrigin.firstMatch(line);
  return origin != null && line.indexOf(_evalPosition, origin.end) != -1;
}
