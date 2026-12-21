import 'package:meta/meta.dart';

/// Regex to extract the org ID from a DSN host (e.g. `o123.ingest.sentry.io` -> `123`).
final RegExp _orgIdFromHostRegExp = RegExp(r'^o(\d+)\.');

/// Extracts the organization ID from a DSN host string.
///
/// Returns the numeric org ID as a string, or `null` if the host does not
/// match the expected pattern (e.g. `o123.ingest.sentry.io`).
@internal
String? extractOrgIdFromDsnHost(String host) {
  final match = _orgIdFromHostRegExp.firstMatch(host);
  return match?.group(1);
}

/// The Data Source Name (DSN) tells the SDK where to send the events
@immutable
class Dsn {
  const Dsn({
    required this.publicKey,
    required this.projectId,
    this.uri,
    this.secretKey,
  });

  /// The Sentry.io public key for the project.
  final String publicKey;

  /// The Sentry.io secret key for the project.
  final String? secretKey;

  /// The ID issued by Sentry.io to your project.
  ///
  /// Attached to the event payload.
  final String projectId;

  /// The DSN URI.
  final Uri? uri;

  Uri get postUri {
    final uriCopy = uri!;
    final segments = uriCopy.pathSegments;
    final projectIndex = _projectIdIndex(uriCopy);
    // A directly constructed DSN can supply the project ID separately.
    final prefixLength =
        projectIndex >= 0 && segments[projectIndex] == projectId
        ? projectIndex
        : segments.length - 1;
    return Uri(
      scheme: uriCopy.scheme,
      host: uriCopy.host,
      port: uriCopy.hasPort ? uriCopy.port : null,
      pathSegments: [
        '',
        if (prefixLength > 0) ...segments.take(prefixLength),
        'api',
        projectId,
        'envelope',
        '',
      ],
    );
  }

  // Only ignore trailing slashes. Empty segments can be part of a proxy path.
  static int _projectIdIndex(Uri uri) =>
      uri.pathSegments.lastIndexWhere((part) => part.isNotEmpty);

  /// Parses a DSN String to a Dsn object
  factory Dsn.parse(String dsn) {
    final uri = Uri.parse(dsn);
    final userInfo = uri.userInfo.split(':');
    final projectIndex = _projectIdIndex(uri);
    if (projectIndex == -1) {
      throw ArgumentError('Project ID not found in the URI path of the DSN');
    }

    return Dsn(
      publicKey: userInfo[0],
      secretKey: userInfo.length >= 2 ? userInfo[1] : null,
      projectId: uri.pathSegments[projectIndex],
      uri: uri,
    );
  }
}
