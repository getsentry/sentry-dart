@_spi(Private) import Sentry
import Foundation

// Dart looks up this class by its stable Objective-C name. The app links
// the plugin statically, so Swift symbols may be stripped in release builds.
@objc(SentryFlutterProfiler)
final class SentryFlutterProfiler: NSObject {
    @objc static func start() {
        SentrySDK.startProfiler()
    }

    @objc static func stop() {
        // Avoid Cocoa's idle-stop warning during setup and in sampled-out sessions.
        if SentrySDK.internal.profiling.currentProfilerId != nil {
            SentrySDK.stopProfiler()
        }
    }

    // The caller frees the returned copy.
    @objc static func copyProfilerId() -> UnsafeMutablePointer<CChar>? {
        guard let id = SentrySDK.internal.profiling.currentProfilerId else { return nil }
        return strdup(id)
    }
}
