# Changelog

Public SDK releases use [Semantic Versioning](https://semver.org/).
The Git tag, Swift package version and podspec use the same version without
a leading `v`. Pin an exact prerelease while the API is evolving.
Each release lists integration changes and any required migration steps.

## Unreleased

- Add [Pilot Studio](examples/AssistantDemo/README.md), an offline iPhone
  example with Swift and Objective-C services. Review a proposed query in the
  app or look up today's opening hours through a Swift App Intent. The sample
  includes permission checks and a separate device QA build.

- Trace ordered Swift and Objective-C module events between state snapshots
  with [`modules.trace`](docs/module-trace.md). The five-SDK demo now covers
  stale cache reuse and a dropped playback update. Event groups use local
  numbers and reports flag missing or evicted evidence.
- Compare an SDK's public runtime field types and dependencies with a reviewed
  [contract](examples/SDKAuthor/README.md). The optional `--contract` mode
  reports breaking changes, review items and compatible additions. The original
  catalog comparison remains available.

- Add private [JUnit reports](docs/junit.md) to the audit and device runners,
  [Swift and Objective-C author checks](examples/SDKAuthor/README.md) for
  catalog changes, and an opt-in [on-device benchmark](docs/benchmark.md).
  The benchmark is confined to the synthetic ModuleDemo.

- Add a Swift and Objective-C module catalog to PilotDebug, plus the
  `modules.list` CLI and MCP tool. Use matching app and host revisions for
  this feature. [ModuleDemo](examples/ModuleDemo/README.md) reproduces a
  stale cache across five mock SDKs with a physical iPhone test suite.

- Add host-side `state.verify` for CLI and MCP, an opt-in USB audit runner
  with redacted reports, and local pause and resume for action plans.
  [Usage](docs/agent-audit.md) covers existing alpha.4 QA builds.
  These host-only features require no iOS SDK changes.

## 0.1.0-alpha.4 — 2026-12-26

- Add the experimental PilotDebug Swift package product for Swift and
  Objective-C hosts, with authorized field reads, snapshots and diffs.
- Add a paired iPhone USB bridge, page change notifications, redacted PNG
  deltas and guarded action plans through the nap CLI and MCP server.
- Include a synthetic AgentDemo and [physical device tests](docs/agent.md).
  The [latency report](docs/memory/NAP-103.md) covers a warm USB session.
  Physical cable reconnection on the new stream still needs verification.

Existing SDK clients need no migration. PilotDebug is opt-in for an isolated
QA target. Enable both DEBUG and NAP_DEVICE_QA for the device build, including
the package targets. CocoaPods keeps the existing five modules.

## 0.1.0-alpha.3 — 2026-12-14

- Add an optional CocoaPods host build phase for Objective-C service headers.
  It generates typed registration helpers and a filtered AI tool catalog.
- Add a working iOS PodDemo and exercise multi-service declarations,
  per-source filtering, removed actions and malformed signatures.
- Share declaration validation and tool schema generation with the Swift plugin.

Existing consumers keep manual registration by default. To opt in, add the
[Podfile phase](README.md#generate-objective-c-bindings-with-cocoapods) and
replace manual registrations for those services with generated installation calls.

## 0.1.0-alpha.2 — 2026-12-14

- Add NAPPlugin for Swift package and Xcode targets. A Swift documentation
  directive generates registration helpers, AI tool metadata and optional
  App Intents using the host Swift toolchain.
- Add PluginDemo for iOS and a macOS command-line integration example.
- Test catalog parity with nap-gen, removal of old declarations, invalid
  method signatures and tool name collisions.

Opt in per Swift target. Existing runtime API, Objective-C generation
scripts and manual registration continue to work without migration.

## 0.1.0-alpha.1 — 2026-12-14

First public preview. No migration is required.

- Register read-only actions with Objective-C blocks or use them from Swift.
  NAPCore checks the declared string fields and asks the host for authorization.
- Add offline text matching, device speech recognition, model proposal review
  and HTTP tool adapters independently.
- Generate registration helpers, tool definitions and optional App Intents
  from Objective-C declarations or Swift documentation directives.
- Install via Swift Package Manager or CocoaPods using the Git tag.
  Run either minimal iOS app or the full sample order demo.

### Known limits

- Public APIs and generated formats may change before 1.0.
- The Swift directive requires the build tools. It is not a Swift macro.
- Speech and Siri require device validation. Provider tests use intercepted
  HTTP requests. Verify the selected live model before deploying it.
- The demo uses fictional orders. Hosts must enforce real session and resource access.
