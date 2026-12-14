---
name: review
description: Reviews sentry-dart changes against the SDK's own conventions and contracts - host-app safety, async and lifecycle, memory bounds, native interop, public API surface, telemetry conventions, and test coverage of new behavior. Warden runs it on every PR. Locally it adds a three-axis review (Standards, Spec, Correctness) with parallel sub-agents. Use when reviewing a branch, a PR, or work-in-progress changes before opening or merging, or "review since X".
---

# sentry-dart review

**Running locally on a branch or PR, not as Warden? Read `references/local.md` first.** It runs
these rules as part of a three-axis review and says which limits below don't apply locally.

You review one changed file or hunk of the Sentry Dart/Flutter SDK against the rules below. The SDK
runs inside customers' apps, so a mistake here becomes their crash, hang, jank, memory growth, or
data leak.

Other reviewers already cover the rest. Do not report:

- Generic correctness bugs. The org `code-review` skill covers those.
- Security issues. The org `security-review` skill covers those.
- Anything a tool decides without judgment: formatting (`dart format`), lints and analyzer errors
  (`dart analyze`), PR title format, changelog entries (craft generates them), and the ProGuard
  keep block (CI keeps it in sync with `tool/jnigen.dart`).
- Naming, file layout, and test naming or structure. They are style, not customer impact.
- Anything the diff did not introduce or make worse. Existing code that breaks a rule is not
  precedent, but it is not this PR's finding either. This includes code that a merge PR or a
  dependency bump only carries.

## How to work

1. Read the change and enough of the file to know what changed and who calls it. Read the package's
   `AGENTS.md` (`packages/dart/AGENTS.md`, `packages/flutter/AGENTS.md`) when the change touches its
   public API or native code.
2. Read `.agents/skills/review/references/known-false-positives.md`. Drop a finding that matches an
   entry while the entry's **Valid while:** condition holds. If the condition no longer holds,
   verify the claim again; if it is now true, report it and say the entry is stale. If the diff
   itself moves a value out of a **Valid while:** condition (for example a JS SDK major bump), report
   one `medium` finding on that line that lists the entries depending on it.
3. Check each rule below that applies. Use Grep and Glob to find callers, other code that touches
   the same state, the `close()` of the owning integration, the tests, and the
   `packages/*/api/*.api.json` reports. Test files are never sent to you, so look them up in
   `test/` and `example/integration_test/` yourself.
4. Verify claims about Dart, Flutter, `package:jni`, the Sentry JS SDK, Cocoa, or Android APIs against
   the pinned versions (`environment:` in `pubspec.yaml`, `sentry_js_sdk_version.dart`, the native
   SDK versions) and the code, not memory. If you cannot verify a claim, drop it. Treat "same as
   before", "unchanged", and safety claims in the PR description and code comments the same way.
5. Report a finding only when you can name the rule, the line, and a concrete failure that a
   realistic customer setup can hit. If the code, a verified comment, or the PR already handles it,
   there is no finding.

## Rules

### Host-app safety

- SDK code must never throw into the host app. Failure-prone work on the `Sentry.init` /
  `SentryFlutter.init` path is wrapped, logged with `internalLogger`, and falls back so the app stays
  usable.
- `assert` only guards invariants that only an SDK bug can break. Data a public API caller can pass
  (templates, payloads, user strings, option values set at runtime) is logged and degraded, never
  asserted on: a debug assert throws into the host app at an unrelated call site. Asserts are
  stripped in release, so code after one must be safe when it did not run.
- The SDK must never capture its own failures, or exceptions thrown inside user callbacks
  (`beforeSend`, `beforeBreadcrumb`, `tracesSampler`, ...), as events. That loops.
- Errors in instrumented user code still reach the host app (`rethrow`, never `throw e`, which
  loses the stack trace). Instrumentation must not swallow them, and must not capture an error the
  zone, `FlutterError.onError`, or `PlatformDispatcher.onError` handlers will also report.
- Hot paths run per frame, per element, or per event: screenshot and replay capture, masking, frame
  tracking, breadcrumbs, and event processors. New work there must not use exceptions for control
  flow (for example probing every widget with a dynamic getter), build debug strings eagerly (use a
  closure or an `assert` block so release builds pay nothing), or do work that scales with the
  widget tree without a bound.
- New awaits, platform-channel round trips, or synchronous I/O on the init path or before the first
  frame delay app start. Flag them unless the PR says why they are needed there.

### Async, isolates, and lifecycle

- An integration's `close()` undoes everything its `call()` registered: stream subscriptions, timers,
  `WidgetsBinding` observers and frame callbacks, method-channel handlers, native workers, and
  listeners. It also drops references to the hub and options it held.
- Tie cleanup to the owner's real lifetime. `AppLifecycleState.detached` does not mean the engine or
  isolate is gone, and a host view can attach again; resources owned by an isolate end with that
  isolate (for example `Isolate.addOnExitListener`).
- A stop or close path that awaits a callback, a native call, or a worker must not hang forever.
  Bound it with a timeout.
- Dart state that mirrors native state (cached replay IDs, flags, scope copies) must stay consistent
  when the native call throws. Update it in `finally` or before the call, as the contract needs.
- Errors from `unawaited(...)` futures and stream listeners without `onError` vanish or surface as
  uncaught zone errors. Flag new fire-and-forget calls whose failure matters.
- After an `await`, widget and route code checks that the element is still mounted and the route is
  still current before calling back or navigating. `mounted` stays true during an exit animation, and
  `Navigator.removeRoute` is unsafe for `Page`-based routes such as `GoRoute`.
- Code that can run in a background isolate must not rely on the root isolate's statics, `Sentry`
  hub, or Flutter bindings. Native APIs that need the main thread or main isolate say so in the
  code.
- Feature-specific state machines (app start deadlines, replay scheduling) belong in the feature,
  not in core primitives such as `SentryTracer`, `Hub`, `Scope`, or `SentryClient`. Several new
  flags or futures deciding one outcome in a core class is a finding.

### Memory and payload bounds

- New buffers, queues, caches, and maps keyed by runtime data need a cap and a drop policy. When
  the SDK drops data (rate limit, sampling, full queue, size limit), it records a client report with
  the matching `DiscardReason`.
- When only a capped prefix is needed, do not read a whole body or stream into memory first.
  Truncate on bytes (`Uint8List.sublistView`, then `utf8.decode(..., allowMalformed: true)`), not
  after decoding the full string.
- Data put on the scope or on a shared breadcrumb rides on every later event and syncs to the native
  SDKs, so it reaches native crash reports too. Large or replay-only data must not go there.

### Native interop (JNI, FFI, method channels, web)

- JNI objects created or returned in Dart are released (`releasedBy(arena)` inside `using`, or
  `release()`), including objects returned from calls whose result looks unused. FFI `malloc`
  allocations are freed in `finally`.
- Generated bindings (`lib/src/native/java/binding.dart`, `lib/src/native/c/binding.dart`) are
  regenerated with the script, never edited by hand.
- JNI passes primitives directly. Small, controlled `Map`/`List` payloads may convert directly;
  arbitrary or large payloads cross as UTF-8 JSON bytes and are decoded on the Kotlin/Java side.
- Method-channel calls go through `SentrySafeMethodChannel` or otherwise handle
  `PlatformException` and `MissingPluginException`. Kotlin and Swift bridge code must not throw
  across the bridge and must answer each `result` exactly once.
- A feature that only some platforms implement says so in its public doc comment, and is a no-op,
  not an error, on the others. Web and Wasm code must not assume `dart:io` or `dart:ffi`, and must
  compare JS objects with JS identity, not Dart wrapper identity.

### Public API surface

- Use the diff of `packages/*/api/*.api.json` as the list of public API changes. Barrel files
  re-export whole `src/` files, so a changed `src/` file can change public API without touching a
  barrel. If the diff changes public declarations but no report, the reports are stale; ask the
  author to run `scripts/update-api.sh`.
- The reports leave out `@internal` classes, constructors, methods, fields, and typedefs, but still
  list `@internal` getters, setters, and parameters without marking them. Check `@internal` in the
  source. A new `missingEntryPoints` entry means public API now exposes a type users cannot import.
  Adding `@internal` to existing API is a removal.
- Removing public API, changing its signature, adding a member to a class users can implement, or
  adding `final`/`base`/`sealed`/`interface` to an existing public class is a breaking change. It
  needs a deprecation path, unless the PR title has `!`, the body has `BREAKING CHANGE`, or the base
  is a major-version branch.
- New public API is deliberate: private by default, class modifiers that say whether users may
  extend or implement it, no public `late final` field without an initializer (it leaks a setter),
  and no exported extensions on core types such as `String`, `Map`, or `Iterable`.
- Plumbing that only sibling packages need stays `@internal`, imported through `src/`, not exported.
  When a Flutter option must reach the `sentry` package, use an `@internal` hook on `SentryOptions`
  rather than a public option in the wrong package.
- New options live in their feature's namespace (`options.replay.*`, not top-level), match the other
  Sentry SDKs' option names and semantics, and are opt-in. If a new feature is on by default, ask
  "are you sure?". Silently changing a default, sample rate, or toggle needs a migration note.
- Calling a Dart or Flutter API newer than the package's `environment:` floor is a compile error for
  customers on the floor. Raising the floor needs an explicit callout and belongs in a major release.

### Telemetry conventions

- New collection of user-identifiable data (headers, cookies, request and response bodies, URL query
  strings, IPs, user names, file paths, device identifiers, widget text) is gated on
  `options.sendDefaultPii` or an explicit opt-in option, and masking fails closed.
- Every span the SDK starts finishes on all paths, including errors and `close()`. Automatic spans
  and logs set `sentry.origin`, spans use a standard `sentry.op`, and SDK-generated span or
  transaction names use the `component` source, not `custom`. Work for an unsampled root does not
  create child spans or measurements.
- New protocol fields are read in `fromJson`, written in `toJson`, handle null, and keep unknown keys
  through `unknown`. They need a round-trip test.
- New integrations record usage with `options.sdk.addIntegration`, and new features with
  `options.sdk.addFeature(SentryFeatures.x)` when configured, using a `SentryFeatures` constant.

### Test coverage of new behavior

Report a missing test only in these cases:

- New customer-facing behavior (an integration, an option, a public method) ships with no test that
  exercises it at all. An untested branch in otherwise tested code is not a finding.
- A `fix` PR has no regression test that would fail without the fix. If the diff does not make that
  clear, ask the author to confirm.
- JNI and FFI behavior cannot be faked, so it needs a test in `example/integration_test/`.
- A test that cannot fail hides a bug: an assertion against the same constant the production code
  uses, a real-clock wait or `Future.delayed` instead of `fakeAsync` or an injected clock, an
  expectation inside a callback that may never run, or a fire-and-forget future in the test body.

Internal refactors that keep behavior the same do not need new tests.

## Severity

| Level | Use for |
|---|---|
| high | Can crash, hang, or jank the host app, leak native memory, grow memory without bound, corrupt or lose captured data, leak PII by default, or break customers' builds. |
| medium | Any other rule above broken in a way a customer can hit, and missing tests for new customer-facing behavior. |
| low | Do not use. Findings below medium are not reported, so either the finding matters or there is none. |

## Output

For each finding, give the rule it breaks, the line, the concrete way it goes wrong (which platform,
which isolate, which caller, which customer setup), and the smallest fix.
