---
name: code-guidelines
description: Enforce Sentry Dart/Flutter SDK code guidelines for implementation, refactoring, and review. Use when implementing features, adding new functionality, refactoring code, reviewing code, designing APIs, modifying public API surface, handling breaking changes, deprecating APIs, writing integrations, or making architecture decisions in any package in this Melos monorepo.
---

Apply these guidelines to all new and modified code across every package in this monorepo. Existing code may not follow these conventions — do not refactor it unless asked.

Use only language features available in the Dart/Flutter versions specified in `AGENTS.md`.

For non-trivial work — a new feature or integration, a public barrel-file change, or a cross-package/native-interop change — load the **design-first** skill to shape the modules and seams before writing code. When writing or modifying tests as part of implementation, also load the **test-guidelines** skill.

## SDK Development Rules

### Integrations

Encapsulate SDK features as `Integration` classes that implement `call()` and `close()`:

- Check feature flags and prerequisites early, log and return if disabled
- Mark the integration as active for usage tracking — see **Usage Tracking** below
- Clean up resources in `close()` if needed
- See `packages/flutter/lib/src/replay/` and `view_hierarchy/` for examples
- Integrations should be order-independent; if yours requires running before/after another, reconsider the design

### Usage Tracking

Record which integrations and features an app actually uses, so usage can be tracked internally. This metadata lives on `options.sdk` and is serialized onto events as `sdk.integrations` / `sdk.features`.

- **`options.sdk.addIntegration('IntegrationName')`** — mark an integration as active. Call it from the integration's `call()`. Do not confuse it with `options.addIntegration(integration)`, which *registers an integration to run* — `options.sdk.addIntegration` only attaches the name as metadata.
- **`options.sdk.addFeature(SentryFeatures.x)`** — mark a feature as used, gated on whether it is actually configured (e.g. a `beforeSend*` callback is set, a privacy option is enabled).
- Use named constants from `SentryFeatures` (`packages/dart/lib/src/constants.dart`, `@internal`) — never inline string literals — so the analytics vocabulary stays consistent. Add a constant there when introducing a new feature.
- Both calls dedupe, so calling them more than once is safe.
- Canonical example: `TrackBeforeSendUsageIntegration` (`packages/dart/lib/src/track_before_send_usage_integration.dart`).

### Logging

Use `internalLogger` for all diagnostic logging. `options.log` is deprecated — migrate any `options.log` calls you encounter to `internalLogger`.

Each package must have its own `internalLogger` instance. If one doesn't exist, create `lib/src/internal_logger.dart`:

```dart
import 'package:meta/meta.dart';
import 'package:sentry/sentry.dart';

/// Logger for the Sentry <Package> SDK.
@internal
const internalLogger = SentryInternalLogger('sentry_<package>');
```

**Log levels:**

| Level | Use for |
|-------|---------|
| `debug` | Routine lifecycle events, configuration confirmations, verbose tracing |
| `info` | Notable but expected events (parsing results, fallback paths taken) |
| `warning` | Recoverable problems (rate limits hit, missing optional config, degraded functionality) |
| `error` | Failures that affect SDK behavior (transport errors, parsing failures) |
| `fatal` | Unrecoverable errors requiring SDK shutdown |

**Lazy evaluation** — use a closure when the message involves expensive computation:

```dart
internalLogger.debug(() => 'Envelope size: ${envelope.computeSize()}');
```

**Logs are debug-only** — all logging is tree-shaken in release builds via `RuntimeChecker.kDebugMode`.

### Tracing & Logs

- Close every span you start, including on error paths
- Automated spans set `sentry.origin` and a standard `sentry.op` ([span operations](https://develop.sentry.dev/sdk/telemetry/traces/span-operations/)); automated structured logs set `sentry.origin`. Use the **span-convention-review** skill for depth

### Initialization

Wrap failure-prone paths during `Sentry.init` / `SentryFlutter.init` in `try/catch`, log with actionable context, and fall back so the app stays usable — SDK init must never crash the host app.

### Assert vs. Log

Ask: **can a caller of the public API reach this with inputs the types allow?**

- **Yes → `internalLogger` and degrade gracefully.** Runtime data (log templates and arguments, payloads, user strings) is never asserted on. A debug-only assert there throws into the host app at an unrelated call site and surfaces as an SDK crash (SDK-CRASHES-DART-182: `SentryTemplateString.format` asserting on a template with no placeholders).
- **No, only an SDK bug can → `assert`.** Internal invariants, impossible branches, misrouted platform calls (`SentryNativeChannel.init` on Android). These catch our mistakes in debug and never reach users.

Option setters (`assert(maxBreadcrumbs >= 0)`) are the grey zone: deterministic, once at init. Existing ones may stay; for new options prefer log + clamp.

Asserts are stripped in release, so code after one must be safe whether or not it fired — if it isn't, you need a real check, not an assert.

### Privacy

- Never collect Personally Identifiable Information (PII) without checking `options.sendDefaultPii`
- Flag any changes that could leak PII for review

### Breaking Changes

- Signal breaking changes clearly (API removals, behavior changes, renamed options)
- Prefer deprecation with migration path over immediate removal

### Native Code (JNI/FFI)

- Release all native memory (JNI local refs, malloc allocations)
- Handle native exceptions gracefully—don't crash the host app

**Bumping a wrapped native SDK** (`chore(deps): update Android SDK / Cocoa SDK …`): read the upstream changelog (usually in the PR body) and check each entry against this codebase — breaking or removed APIs, new requirements, and behavior changes that affect existing integrations. Update native bridge code, method channels, or platform-specific implementations in the same PR when the bump requires it.

### File Organization

**Group by feature, not by type.** A processor or integration a feature owns lives in that feature's dir (a replay processor in `replay/`); a cross-cutting one earns its own top-level concept dir (`exception/`, `enricher/`). Cohesive subsystems already do this — `transport/`, `telemetry/span/`, and `native/` (the binding boundary to the platform SDKs; features *call* it rather than embed native code). Native interop is special for testing and memory, not for placement — see design-first and the **Native Code (JNI/FFI)** rules above.

Two shapes are **scatter** — grow neither, and don't read the repo's current use of them as the target:

- **Type-buckets** (`event_processor/`, `integrations/`) collect classes for sharing a base type. A bucket legitimately holds only its runner (`run_event_processors.dart`); the base contract belongs at `src/` root (`event_processor.dart`, beside `integration.dart`). Keep enrichment, exceptions, and dedup in their feature homes, and keep screenshot/replay processors beside their features.
- **The loose `src/` root.** Core primitives (`hub.dart`, `scope.dart`, `sentry_client.dart`, the `sentry.dart` barrel) belong there; feature code does not. Both transaction and streaming tracing implementations live under `telemetry/span/`, alongside shared sampling, propagation, and instrumentation.

*Where* a given piece goes is a locality judgment — see **design-first** (Shape the modules).

## Modern Dart

Prefer modern Dart (3.5+) where it improves clarity — sealed classes for exhaustive matching, records for multi-value returns, pattern matching and switch expressions, extension types for zero-cost wrappers, enhanced enums, and class modifiers (`final` / `base` / `interface`). Don't force them where plain code reads better.

## API & Dart Style

Shape the public surface deliberately — see **design-first** for module shape. These habits matter more in an SDK than in app code, and several are easy to get wrong:

- **Private by default.** Keep declarations private; widen to public only when a type is genuinely part of the SDK's API. Every public symbol is a maintenance burden and a breaking-change liability — see `packages/dart/AGENTS.md` on the barrel-file cascade.
- **Control extension with class modifiers.** Use `final` / `base` / `interface` / `sealed` to declare whether a public class may be extended or implemented — without them every public class is implicitly both, and you can't evolve it without breaking consumers.
- **No public `late final` field without an initializer.** It silently defines a public *setter*, leaking API surface — use a normal field or an explicit getter instead.
- **Prefer a function to a one-member abstract class**, and avoid classes of only static members.
- **Keep imports inside `lib`.** Never let an import cross the `lib` boundary (`../lib/...`, or into another package's `src/`) — relative imports that escape `lib` create duplicate library instances Dart treats as unrelated.
- **Re-raise with `rethrow`, never `throw e`.** `throw e` resets the stack trace to the rethrow site; `rethrow` preserves the origin — and stack-trace fidelity is the product.

For everything else — naming, asynchrony, nullability, parameters, equality — follow **Effective Dart**; a frontier model and `dart analyze` already apply most of it, so it isn't restated here. The full checklist (and the standard the `review` skill cites) is in [references/effective-dart.md](references/effective-dart.md).

## Documentation Comments

Prefer self-documenting code — clear names and structure so comments become unnecessary.

**Comment when:**

- **Public APIs** — document for users who can't see the implementation.
- **Non-obvious *why*** — reasoning not clear from the code (workarounds, edge cases, constraints).

**Don't comment when:**

- **Obvious behavior** — don't describe what the code plainly does.
- **Inline play-by-play** — don't narrate every step of a method.

**`dart doc` gotchas** (tooling behavior, not taste):

- Document a getter *or* its setter, never both — `dart doc` merges the pair and discards the setter's comment.
- The first sentence becomes the summary in API listings — keep it standalone in its own paragraph.
- Put doc comments *before* annotations (`@override`, `@internal`); placed after, `dart doc` won't associate them with the declaration.

Remaining doc-comment style (`///`, `[bracket]` references) is standard Effective Dart — see [references/effective-dart.md](references/effective-dart.md).
