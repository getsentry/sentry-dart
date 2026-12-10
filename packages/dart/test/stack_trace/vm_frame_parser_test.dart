import 'package:sentry/src/stack_trace/vm_frame_parser.dart';
import 'package:stack_trace/stack_trace.dart';
import 'package:test/test.dart';

void main() {
  group('parseVmFrame', () {
    test('parses lines like Frame.parseVM', () {
      const lines = [
        // Frames as the VM prints them.
        '#0      baz (file:///pathto/test.dart:50:3)',
        '#1      Foo.bar.<anonymous closure> (package:app/foo.dart:46:9)',
        '#2      main.<anonymous closure>.<anonymous closure> (package:a/b.dart)',
        '#3      main (dart:core/list.dart:10)',
        '#12     new Foo (file:///C:/X%20Project%20(x86)/frames.dart:1:2)',
        '#4      Foo.+ (package:a/b.dart:1:2)',
        '#5      foo (<data:application/dart>:1:2)',
        '#6 Foo (async/future.dart:0:0)',
        '#7\tfoo (a.dart:1:2)',
        '...',
        // Members rewritten to `<async>` and `<fn>`.
        '#0      <main_async_body> (file:///a.dart:1:2)',
        '#0      Foo.<<anonymous closure>_async_body> (file:///a.dart:1:2)',
        '#0      a<b<c_async_body>d<e>.<x_async_body (a.dart)',
        '#0      <_async_body> (a.dart:1)',
        '#0      <anonymous closure>_async_body> (a.dart:1)',
        // Ambiguous separators and line/column groups.
        '#0      Foo.bar (a b) (file:///a.dart:1:2)',
        '#0      f ( (a.dart:1:2)',
        '#0      f (a.dart:1:2) ()',
        '#0      f (:1:2)',
        '#0      f (1:2:3:4)',
        '#0      f (a.dart:1:)',
        '#0      f (a.dart::1)',
        '#0      f (12)',
        '#0      f (a.dart:99999999999999999999999)',
        '#0      f (http://[:1)',
        // Lines that are not VM frames.
        '    #00 abs 000000723d6346d7 _kDartIsolateSnapshotInstructions+0x1e26d7',
        '#0      f (a.dart:1:2)\r',
        '#0      f\r (a.dart:1:2)',
        '#0\r\n      f (a.dart:1:2)',
        '#0      f ()',
        '#0 (a.dart:1:2)',
        '#0      f(a.dart:1:2)',
        '#      f (a.dart:1:2)',
        '0      f (a.dart:1:2)',
        ' #0      f (a.dart:1:2)',
        '#0',
        '#0 ',
        '',
        'package:app/foo.dart 46:9  Foo.bar',
        '    at Object.foo (https://example.com/main.dart.js:560:28)',
      ];

      for (final line in lines) {
        expect(
          _describe(parseVmFrame(line)),
          _describe(Frame.parseVM(line)),
          reason: line,
        );
      }
    });
  });
}

List<Object?> _describe(Frame frame) => [
  frame.runtimeType,
  frame.uri,
  frame.line,
  frame.column,
  frame.member,
];
