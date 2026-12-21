import '../../bin/flutter_symbol_collector.dart' show githubAuth;

void main() {
  if (githubAuth.token != 'dummy-token') {
    throw StateError('Expected GitHub authentication with the test token');
  }
}
