# Improvement ideas

This is a menu of possible follow-up work, not a promise that every item is planned. The first few items give the biggest maintainability and contributor-experience gains.

## High-impact next steps

1. **Add macOS CI.** Build the app and run `test.sh` on a supported macOS runner for every pull request. Include at least one Intel or Apple Silicon build if both architectures are supported.
2. **Centralize build configuration.** `build.sh` and `test.sh` now discover Swift files from the root feature folders automatically. A small project/build manifest could also centralize framework links, bundle settings, and signing details.
3. **Break the verification suite into focused tests.** `Tests/VerifyMacPort.swift` is a useful smoke/regression suite, but it is one large file. Split it into named test groups or migrate pure logic to XCTest, keeping AppKit rendering tests on macOS.
4. **Add screenshots and a short demo.** Show the menu-bar controls, widget modes, and Vibe Mode in the README so users can evaluate the app before building it.
5. **Document permissions and network behavior in one place.** List what Automation and optional audio-recording access enable, which lyric/artwork/update services are contacted, and what data is sent or cached.

## Build and release

- Introduce a reproducible Xcode project or Swift package/build manifest where appropriate, and document why the app still needs custom bundle/signing steps.
- Add CI checks for formatting, build success, tests, and release bundle contents.
- Automate release archives and publish checksums; consider Developer ID signing and notarization for downloadable releases.
- Add a release checklist that verifies version values agree across `AppVersionInfo.swift`, `Info.plist`, the README badges, and `CHANGELOG.md`.
- Test both clean builds and upgrades that already have settings/cache data. Document supported CPU architectures and the minimum macOS version.

## Code organization and quality

- Divide the large `MainOverlayWindow.swift`, `FullscreenVibeWindow.swift`, and `StatusBarService.swift` responsibilities into smaller controllers/components as they evolve.
- Separate pure models/timing/color logic from AppKit where practical so more behavior can be tested without creating windows.
- Add targeted tests for settings migrations, timestamp edge cases, provider failures, cache expiry, and malformed metadata.
- Add a linter/formatter and agree on Swift naming, file-size, and documentation-comment conventions.
- Prefer structured logging over scattered diagnostic output, with a documented way to enable verbose logs.
- Audit concurrency and cancellation for network requests, update checks, audio capture, and app shutdown.

## User experience and operations

- Add keyboard-shortcut customization, clearer conflict detection, and a searchable in-app quick guide.
- Audit VoiceOver labels, keyboard navigation, reduced-motion behavior, contrast, and dynamic text sizing.
- Add diagnostics export that users can attach to bug reports, with private paths and track metadata excluded by default.
- Improve update error messages and release-note visibility when offline or when GitHub is unavailable.
- Make cache size/age visible and offer separate controls for lyric and artwork caches.
- Add a documented troubleshooting page for media permissions, browser detection, audio capture, and unsigned builds.

## Project stewardship

- Clarify the relationship between the upstream Windows project and this unofficial port, including which license terms apply to each component and to redistributed binaries.
- Add contribution guidelines, an issue/bug-report template, and a security contact/reporting policy.
- Maintain a compatibility matrix for macOS versions, music apps, browsers, and known limitations.
- Keep the changelog focused on user-visible changes and link each release to its build artifacts and test status.
