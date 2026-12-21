import 'package:sentry/sentry.dart';

const fakeDsn = 'https://abc@def.ingest.sentry.io/1234567';

SentryOptions defaultTestOptions() {
  return SentryOptions(dsn: fakeDsn)
    // ignore: invalid_use_of_internal_member
    ..automatedTestMode = true
    // Without it, the client sends every envelope to fakeDsn's real host.
    ..transport = _NoNetworkTransport();
}

class _NoNetworkTransport implements Transport {
  @override
  Future<SentryId?> send(SentryEnvelope envelope) async =>
      envelope.header.eventId ?? SentryId.empty();
}
