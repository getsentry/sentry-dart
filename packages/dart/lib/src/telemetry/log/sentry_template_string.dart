import '../../utils/internal_logger.dart';

class SentryTemplateString {
  SentryTemplateString(this.template, this.arguments);

  final String template;
  final List<dynamic> arguments;
  static final _regex = RegExp(r'%(?:%|s)');

  String format() {
    assert(arguments.isNotEmpty, 'No arguments provided for template.');

    int argIndex = 0;
    var foundPlaceholders = false;
    final string = template.replaceAllMapped(_regex, (Match m) {
      final token = m[0];
      if (token == '%%') {
        // `%%` → literal `%`
        return '%';
      }
      foundPlaceholders = true;

      // `%s` → next argument or empty if none left
      if (argIndex < arguments.length) {
        final value = arguments[argIndex++];
        try {
          return value.toString();
        } catch (e) {
          // If toString() fails, return empty string
          return '';
        }
      }
      return '';
    });

    if (!foundPlaceholders) {
      internalLogger.warning(
        () =>
            'Log template "$template" has no %s placeholders, '
            'its ${arguments.length} argument(s) were not inserted.',
      );
    }

    return string;
  }

  @override
  String toString() {
    return format();
  }
}
