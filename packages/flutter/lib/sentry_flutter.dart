/// A Flutter client for Sentry.io crash reporting.
library;

// ignore: invalid_export_of_internal_element
export 'package:sentry/sentry.dart';

export 'src/bindings/binding_wrapper.dart' show SentryWidgetsFlutterBinding;
export 'src/feedback/sentry_feedback_form.dart';
export 'src/attachments/flutter_sentry_attachment.dart';
export 'src/enrichment/load_release_integration.dart';
export 'src/exception/on_error_integration.dart';
export 'src/navigation/sentry_navigator_observer.dart';
export 'src/navigation/sentry_display.dart';
export 'src/navigation/sentry_display_widget.dart';
export 'src/replay/replay_api.dart' show SentryReplay;
export 'src/replay/replay_quality.dart';
export 'src/profiling/sentry_profiling_options.dart';
export 'src/screen_capture/masking_config.dart' show SentryMaskingDecision;
export 'src/screen_capture/sentry_mask_widget.dart';
export 'src/screenshot/sentry_screenshot_quality.dart';
export 'src/screen_capture/sentry_screenshot_widget.dart'
    hide sentryScreenshotWidgetGlobalKey;
export 'src/screen_capture/sentry_unmask_widget.dart';
export 'src/assets/sentry_asset_bundle.dart' show SentryAssetBundle;
export 'src/sentry_flutter.dart';
export 'src/sentry_flutter_options.dart';
export 'src/screen_capture/sentry_privacy_options.dart';
export 'src/replay/sentry_replay_options.dart';
export 'src/sentry_widget.dart' hide sentryWidgetGlobalKey;
export 'src/user_interaction/sentry_user_interaction_widget.dart';
export 'src/webview/sentry_web_view_script.dart';
