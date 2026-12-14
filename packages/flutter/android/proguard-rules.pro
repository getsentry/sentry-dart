# Keep classes and their nested classes accessed via JNI from the `package:jni`-generated
# bindings in lib/src/native/java/binding.dart. This block is generated from the `classes:`
# list in tool/jnigen.dart by scripts/generate-sentry-java-proguard.sh -- do not hand-edit
# the block below, run the script again after changing tool/jnigen.dart instead.
# NOTE: scripts/generate-sentry-java-proguard.sh (and the CI step that keeps this block in
# sync with tool/jnigen.dart) is only needed while https://github.com/dart-lang/native/issues/681
# isn't completed -- once jnigen generates these keep rules itself, that script goes away.
# This block stays either way; only how it's produced changes.
# AUTO-GENERATED-START
-keep,includedescriptorclasses class io.sentry.android.core.SentryAndroid { *; }
-keep,includedescriptorclasses class io.sentry.android.core.SentryAndroid$* { *; }
-keep,includedescriptorclasses class io.sentry.android.core.SentryAndroidOptions { *; }
-keep,includedescriptorclasses class io.sentry.android.core.SentryAndroidOptions$* { *; }
-keep,includedescriptorclasses class io.sentry.android.core.InternalSentrySdk { *; }
-keep,includedescriptorclasses class io.sentry.android.core.InternalSentrySdk$* { *; }
-keep,includedescriptorclasses class io.sentry.android.core.BuildConfig { *; }
-keep,includedescriptorclasses class io.sentry.android.core.BuildConfig$* { *; }
-keep,includedescriptorclasses class io.sentry.android.replay.ReplayIntegration { *; }
-keep,includedescriptorclasses class io.sentry.android.replay.ReplayIntegration$* { *; }
-keep,includedescriptorclasses class io.sentry.android.replay.ScreenshotRecorderConfig { *; }
-keep,includedescriptorclasses class io.sentry.android.replay.ScreenshotRecorderConfig$* { *; }
-keep,includedescriptorclasses class io.sentry.flutter.SentryFlutterPlugin { *; }
-keep,includedescriptorclasses class io.sentry.flutter.SentryFlutterPlugin$* { *; }
-keep,includedescriptorclasses class io.sentry.flutter.ReplayRecorderCallbacks { *; }
-keep,includedescriptorclasses class io.sentry.flutter.ReplayRecorderCallbacks$* { *; }
-keep,includedescriptorclasses class io.sentry.flutter.ReplayFlushListener { *; }
-keep,includedescriptorclasses class io.sentry.flutter.ReplayFlushListener$* { *; }
-keep,includedescriptorclasses class io.sentry.Sentry { *; }
-keep,includedescriptorclasses class io.sentry.Sentry$* { *; }
-keep,includedescriptorclasses class io.sentry.SentryOptions { *; }
-keep,includedescriptorclasses class io.sentry.SentryOptions$* { *; }
-keep,includedescriptorclasses class io.sentry.SentryReplayOptions { *; }
-keep,includedescriptorclasses class io.sentry.SentryReplayOptions$* { *; }
-keep,includedescriptorclasses class io.sentry.SentryReplayEvent { *; }
-keep,includedescriptorclasses class io.sentry.SentryReplayEvent$* { *; }
-keep,includedescriptorclasses class io.sentry.SentryLevel { *; }
-keep,includedescriptorclasses class io.sentry.SentryLevel$* { *; }
-keep,includedescriptorclasses class io.sentry.Hint { *; }
-keep,includedescriptorclasses class io.sentry.Hint$* { *; }
-keep,includedescriptorclasses class io.sentry.ReplayRecording { *; }
-keep,includedescriptorclasses class io.sentry.ReplayRecording$* { *; }
-keep,includedescriptorclasses class io.sentry.protocol.SentryId { *; }
-keep,includedescriptorclasses class io.sentry.protocol.SentryId$* { *; }
-keep,includedescriptorclasses class io.sentry.protocol.SdkVersion { *; }
-keep,includedescriptorclasses class io.sentry.protocol.SdkVersion$* { *; }
-keep,includedescriptorclasses class io.sentry.rrweb.RRWebOptionsEvent { *; }
-keep,includedescriptorclasses class io.sentry.rrweb.RRWebOptionsEvent$* { *; }
# AUTO-GENERATED-END

# Don't rely on sentry-java's consumer rules to keep what the bindings call: from 9.0.0 they
# no longer keep io.sentry enum members, SentryOptions subclass members or io.sentry.**
# native methods. The block above keeps every bound class itself, and this plugin declares no
# native methods. sentry-android-core still ships `-keepattributes LineNumberTable,SourceFile`.
# Platform classes bound by jnigen (android.*, java.*) need no rules; R8 doesn't process them.
