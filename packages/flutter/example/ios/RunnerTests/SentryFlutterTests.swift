//
//  RunnerTests.swift
//  RunnerTests
//
//  Created by Denis Andrašec on 07.08.23.
//

import XCTest
import sentry_flutter
@_spi(Private) import Sentry
#if os(iOS)
import Flutter
import sentry_flutter_objc
import UIKit
#endif

// swiftlint:disable function_body_length line_length

final class SentryFlutterTests: XCTestCase {

  private var fixture: Fixture!

  override func setUp() {
    super.setUp()
    fixture = Fixture()
  }

  func testContinuousProfilingConfiguration() throws {
    let sut = fixture.getSut()
    sut.update(options: fixture.options, with: [:])
    XCTAssertNil(fixture.options.configureProfiling)

    sut.update(options: fixture.options, with: [
      "profiling": ["sessionSampleRate": 0.25, "profileAppStarts": true]
    ])
    let configure = try XCTUnwrap(fixture.options.configureProfiling)
    let profile = SentryProfileOptions()
    configure(profile)
    XCTAssertEqual(profile.sessionSampleRate, 0.25)
    XCTAssertEqual(profile.lifecycle, .manual)
    XCTAssertTrue(profile.profileAppStarts)
  }

  func testUpdate() {
    let sut = fixture.getSut()

    sut.update(
      options: fixture.options,
      with: [
        "dsn": "https://e85b375ffb9f43cf8bdf9787768149e0@o447951.ingest.sentry.io/5428562",
        "sampleRate": NSNumber(value: 0.25),
        "debug": true,
        "environment": "fixture-environment",
        "release": "fixture-release",
        "enableAutoSessionTracking": false,
        "attachStacktrace": false,
        "diagnosticLevel": "warning",
        "autoSessionTrackingIntervalMillis": NSNumber(value: 9001),
        "dist": "fixture-dist",
        "enableAutoNativeBreadcrumbs": false,
        "enableNativeCrashHandling": false,
        "maxBreadcrumbs": NSNumber(value: 9002),
        "sendDefaultPii": true,
        "maxCacheItems": NSNumber(value: 9003),
        "enableWatchdogTerminationTracking": false,
        "sendClientReports": false,
        "maxAttachmentSize": NSNumber(value: 9004),
        "captureFailedRequests": false,
        "enableAppHangTracking": false,
        "appHangTimeoutIntervalMillis": NSNumber(value: 10000),
        "proxy": [
          "host": "localhost",
          "port": NSNumber(value: 8080),
          "type": "hTtP", // mixed case to check enum mapping
          "user": "admin",
          "pass": "0000"
        ]
      ]
    )

    XCTAssertEqual("https://e85b375ffb9f43cf8bdf9787768149e0@o447951.ingest.sentry.io/5428562", fixture.options.dsn)
    XCTAssertEqual(0.25, fixture.options.sampleRate?.doubleValue)
    XCTAssertEqual(true, fixture.options.debug)
    XCTAssertEqual("fixture-environment", fixture.options.environment)
    XCTAssertEqual("fixture-release", fixture.options.releaseName)
    XCTAssertEqual(false, fixture.options.enableAutoSessionTracking)
    XCTAssertEqual(false, fixture.options.attachStacktrace)
    XCTAssertEqual(SentryLevel.warning, fixture.options.diagnosticLevel)
    XCTAssertEqual(9001, fixture.options.sessionTrackingIntervalMillis)
    XCTAssertEqual("fixture-dist", fixture.options.dist)
    XCTAssertEqual(false, fixture.options.enableAutoBreadcrumbTracking)
    XCTAssertEqual(false, fixture.options.enableCrashHandler)
    XCTAssertEqual(false, fixture.options.enableCrashHandler)
    XCTAssertEqual(9002, fixture.options.maxBreadcrumbs)
    XCTAssertEqual(true, fixture.options.sendDefaultPii)
    XCTAssertEqual(9003, fixture.options.maxCacheItems)
    XCTAssertEqual(false, fixture.options.enableWatchdogTerminationTracking)
    XCTAssertEqual(false, fixture.options.sendClientReports)
    XCTAssertEqual(9004, fixture.options.maxAttachmentSize)
    XCTAssertEqual(false, fixture.options.enableCaptureFailedRequests)
    XCTAssertEqual(false, fixture.options.enableAppHangTracking)
    XCTAssertEqual(10, fixture.options.appHangTimeoutInterval)

    XCTAssertNotNil(fixture.options.urlSession)
    XCTAssertEqual(true, fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesHTTPEnable as String] as? Bool)
    XCTAssertEqual("localhost", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesHTTPProxy as String] as? String)
    XCTAssertEqual(8080, fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesHTTPPort as String] as? Int)
    XCTAssertEqual("admin", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFProxyUsernameKey as String] as? String)
    XCTAssertEqual("0000", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFProxyPasswordKey as String] as? String)
  }

  func testUpdateEnablesLogsAndMetrics() {
    let sut = fixture.getSut()

    sut.update(options: fixture.options, with: [:])

    XCTAssertEqual(true, fixture.options.enableLogs)
    XCTAssertEqual(true, fixture.options.enableMetrics)
  }

  func testUpdateSocksProxy() {
    let sut = fixture.getSut()

    sut.update(
      options: fixture.options,
      with: [
        "proxy": [
          "host": "localhost",
          "port": 8080,
          "type": "sOcKs", // mixed case to check enum mapping
          "user": "admin",
          "pass": "0000"
        ]
      ]
    )

    #if os(macOS)
    XCTAssertNotNil(fixture.options.urlSession)
    XCTAssertEqual(true, fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesSOCKSEnable as String] as? Bool)
    XCTAssertEqual("localhost", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesSOCKSProxy as String] as? String)
    XCTAssertEqual(8080, fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFNetworkProxiesSOCKSPort as String] as? Int)
    XCTAssertEqual("admin", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFProxyUsernameKey as String] as? String)
    XCTAssertEqual("0000", fixture.options.urlSession?.configuration.connectionProxyDictionary?[kCFProxyPasswordKey as String] as? String)
    #else
    XCTAssertNil(fixture.options.urlSession)
    #endif
  }

  #if os(iOS)
  func testFallbackDisplayRefreshRateOnIPhoneWithoutHighRefreshRateKeyCapsAt60() {
    let refreshRate = SentryFlutter.fallbackDisplayRefreshRate(
      maximumFramesPerSecond: 120,
      hardwareModel: "iPhone16,1",
      sceneRole: .windowApplication,
      infoDictionary: [:]
    )

    XCTAssertEqual(60, refreshRate)
  }

  func testFallbackDisplayRefreshRateOnIPhoneWithHighRefreshRateKeyFalseCapsAt60() {
    let refreshRate = SentryFlutter.fallbackDisplayRefreshRate(
      maximumFramesPerSecond: 120,
      hardwareModel: "iPhone16,1",
      sceneRole: .windowApplication,
      infoDictionary: ["CADisableMinimumFrameDurationOnPhone": NSNumber(value: false)]
    )

    XCTAssertEqual(60, refreshRate)
  }

  func testFallbackDisplayRefreshRateOnIPhoneWithHighRefreshRateKeyTrueReturnsMaximum() {
    let refreshRate = SentryFlutter.fallbackDisplayRefreshRate(
      maximumFramesPerSecond: 120,
      hardwareModel: "iPhone16,1",
      sceneRole: .windowApplication,
      infoDictionary: ["CADisableMinimumFrameDurationOnPhone": NSNumber(value: true)]
    )

    XCTAssertEqual(120, refreshRate)
  }

  func testFallbackDisplayRefreshRateOnIPhoneWithHighRefreshRateKeyStringYesReturnsMaximum() {
    let refreshRate = SentryFlutter.fallbackDisplayRefreshRate(
      maximumFramesPerSecond: 120,
      hardwareModel: "iPhone16,1",
      sceneRole: .windowApplication,
      infoDictionary: ["CADisableMinimumFrameDurationOnPhone": NSString(string: "YES")]
    )

    XCTAssertEqual(120, refreshRate)
  }

  func testFallbackDisplayRefreshRateForIPhoneOnlyAppOnIPadWithoutHighRefreshRateKeyReturnsMaximum() {
    let refreshRate = SentryFlutter.fallbackDisplayRefreshRate(
      maximumFramesPerSecond: 120,
      hardwareModel: "iPad14,5",
      sceneRole: .windowApplication,
      infoDictionary: [:]
    )

    XCTAssertEqual(120, refreshRate)
  }

  func testReplayUsesPlaceholderForNonStringTouchElement() throws {
    let message = try replayTouchMessage(["element": NSNull()])
    XCTAssertEqual(message, "?")
  }

  func testReplayPreservesTouchElementAndLabel() throws {
    let message = try replayTouchMessage(["element": "Button", "label": "Save"])
    XCTAssertEqual(message, "Button(Save)")
  }

  private func replayTouchMessage(_ item: [String: Any]) throws -> String {
    let breadcrumb = Breadcrumb(level: .info, category: "ui.click")
    breadcrumb.data = ["path": [item]]
    let converter = SentryFlutterReplayBreadcrumbConverter()
    let event = try XCTUnwrap(converter.convert(from: breadcrumb) as? SentryRRWebBreadcrumbEvent)
    let payload = try XCTUnwrap(event.data?["payload"] as? [String: Any])
    return try XCTUnwrap(payload["message"] as? String)
  }

  func testReplayCompletesMissingFrames() {
    let channel = ReplayScreenshotChannel()
    let provider: SentryViewScreenshotProvider = SentryFlutterReplayScreenshotProvider(
      channel: channel, replayIdProvider: { nil }
    )
    let view = UIView()

    for reply: Any? in [nil, FlutterError(code: "capture", message: nil, details: nil), FlutterMethodNotImplemented] {
      channel.reply = reply
      var frames = [UIImage]()
      provider.image(view: view) { frames.append($0) }
      XCTAssertEqual(frames.count, 1)
      XCTAssertNil(frames.first?.pngData())
    }
  }
  #endif
}

#if os(iOS)
private final class ReplayScreenshotChannel: FlutterMethodChannel {
  var reply: Any?

  override func invokeMethod(_ method: String, arguments: Any?, result callback: FlutterResult?) {
    callback?(reply)
  }
}
#endif

extension SentryFlutterTests {
  final class Fixture {

    var options = Options()

    func getSut() -> SentryFlutter {
      return SentryFlutter()
    }
  }
}

// swiftlint:enable function_body_length line_length
