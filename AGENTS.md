# AGENTS.md — Engineering Guide for Preview++

This repository implements **Preview++**, a native macOS **26.0+ (Tahoe)** PDF annotator, Markdown/LaTeX workspace, EPUB reader, image viewer, and `ppp` CLI built with **Swift 6.2** and **zero third-party Swift package dependencies**.

Our job is to **make the user's life simpler**—that is one of our highest priorities alongside **staying all-native** and **staying fast**. All coding agents and human contributors should follow the same engineering model described here.

> **Start here**: Before exploring or editing code, read [Architecture.md](Architecture.md) to get a clear high-level outlook of the repository—package boundaries, module layout, end-to-end data flow, and persistence/UI invariants. Do it once to get a clear understanding of the project. You don't need to do it again and again (unless you really need to).

---

## 1. Core Engineering Mindset

### 1.1 Make the User's Life Simpler
- **User simplicity is a top-level goal**, equal in priority to staying native and staying fast.
- Design every feature, fix, and interaction to remove friction and cognitive load from the user's reading, annotation, and note-taking workflow.
- Prefer smart defaults, obvious behavior, and fewer steps over extra settings, modal dialogs, or cluttered UI. If a change makes the interface noisier or forces the user to think harder, simplify it.

### 1.2 All Native, Zero Third-Party Swift Dependencies
- Keep `dependencies: []` in [Package.swift](Package.swift). Do not add external SwiftPM packages, Electron/Node/Python runtime dependencies, or remote CDNs.
- Build on native Apple frameworks: `SwiftUI`, `AppKit`, `PDFKit`, `CoreGraphics`, `WebKit`, `Vision`, `ImageIO`, `CryptoKit`, `UniformTypeIdentifiers`, `CoreServices` (`FSEvents`), `SQLite3`, `Quartz`, `Observation`, and `Synchronization`.
- The only bundled third-party assets are the offline JS renderers in `Sources/PreviewMarkdown/Resources/` (`mermaid.min.js` and `mathjax-tex-svg.js`, alongside their license files). Keep rendering 100% offline.

### 1.3 Apple-Native First, Custom Only When Proven Insufficient
Follow this strict decision order before writing custom infrastructure:
1. **Check Apple's native capabilities first.** Inspect what macOS 26 / AppKit / SwiftUI / PDFKit / Foundation / Vision / Quartz / SQLite3 already provide (for example: Liquid Glass APIs, `UndoManager`, `PDFView`/`PDFAnnotation`, `NSTextView`, `FSEvents`, `VNRecognizeTextRequest`, `NSCache`, `UTType`, `CryptoKit`, Keychain `Security`, and native pasteboard / drag-and-drop).
2. **Prove a concrete limitation before going custom.** Only write a custom layer when the native API demonstrably falls short—such as:
   - `WorkspaceWindow` ([WorkspaceWindow.swift](Sources/PreviewApp/AppCoordination/WorkspaceWindow.swift)) intercepting mouse events before SwiftUI so tab dragging runs at 60fps without SwiftUI gesture lag.
   - `InteractivePDFView` ([InteractivePDFView.swift](Sources/PreviewPDF/PDFCanvas/InteractivePDFView.swift)) invalidating PDFKit tiles/overlay backing and managing custom text-box/image-object editing where `PDFAnnotation` rendering or interaction is incomplete.
   - `PDFRedaction` ([PDFRedaction.swift](Sources/PreviewPDF/PDFRedaction.swift)) rasterizing marked regions so underlying selectable text, annotations, and metadata are genuinely stripped.
   - `SplitPaneLayoutCalculator` ([SplitPaneLayoutCalculator.swift](Sources/PreviewCore/SplitPaneLayoutCalculator.swift)) enforcing minimum pane widths cleanly across resizes.
3. **Isolate and bridge custom fallbacks.** Keep any custom implementation small and well-bounded, add a brief comment explaining *why* the native API was insufficient, and bridge cleanly back to native appearance, accessibility, responder chain, and `UndoManager` lifecycle semantics.

### 1.4 Efficiency by Design
- Protect Preview++'s core advantages: **fast cold start**, **low RSS memory**, **small app bundle**, and **60fps interaction**.
- **Never block the main thread** with heavy I/O or compute: keep recursive file scanning, `FSEvents` handling, wikilink indexing, Vision OCR, full-workspace search, graph layout physics, and thumbnail generation off the main actor.
- **Minimize SwiftUI invalidation**: keep `@Observable` state granular and avoid mutating broad session properties on high-frequency paths (typing, scrolling, live tab drag, divider resize).
- **Avoid redundant allocations and disk churn**: cache decoded thumbnails/images (`NSCache`) with bounded footprints, debounce persistence where appropriate, and write surgical changes rather than rewriting whole files or unrequested modules.

### 1.5 Zero Regressions
Existing workflows are hard invariants. Never break:
- **Window & tab lifecycle**: independent windows vs. workspace windows, split-pane tab grouping, closing tabs cleanly without zoom flashes, and `⌘⇧T` restore.
- **PDF editing & tools**: continuous armed tools (`Esc` and re-clicking the active tool deactivate to browse), `UndoManager` grouping, autosave, SHA-256 disk-conflict detection, and annotation/image-object persistence.
- **File safety**: workspace scope boundaries ([WorkspaceScopeGate.swift](Sources/PreviewCore/WorkspaceScopeGate.swift)) and **copy-never-move** guarantees for external drops and PDF merges ([ForeignFileCacheService.swift](Sources/PreviewCore/ForeignFileCacheService.swift)).
- **Appearance & accessibility**: dynamic Light/Dark sync without flicker when toggling sidebars, plus **Reduce Transparency** and **Increase Contrast** for Liquid Glass UI.
- **CI checks** in [.github/workflows/ci.yml](.github/workflows/ci.yml).

### 1.6 Hunt for Regressions & Test for Regressions
Every feature or bug fix requires proactive regression analysis:
1. **Before editing (baseline & surfaces)**:
   - **Check for failing tests beforehand**: run `swift test` (or at minimum the affected test target first, and the full suite before wrapping up) to establish a clean baseline so pre-existing failures are caught early and CI is never left red.
   - Read the target files, their callers, and existing tests, and explicitly identify the regression surfaces your change touches:
     - Independent window vs. workspace window
     - Single pane vs. split pane
     - Saved file vs. untitled document
     - In-workspace file vs. foreign/external file
     - Undo / redo and autosave / reload after external disk edits
     - Persistence across app relaunch (SQLite round-trip)
     - Light/Dark appearance, Reduce Transparency, and Increase Contrast
2. **While implementing**: add `XCTest` unit or integration tests covering **both** the new behavior and the adjacent regression paths. For bug fixes, write a test that reproduces the failure before (or alongside) verifying the fix. Keep tests fast, isolated, and deterministic.
3. **After editing (always check build & CI parity)**:
   - **Always verify the build and full test suite after you are done**: run `swift build -c release` and the full `swift test` suite (matching [.github/workflows/ci.yml](.github/workflows/ci.yml)) after your final edit so there are zero failing tests and no failing CI.
   - **Respect CI regression guards**: `.github/workflows/ci.yml` explicitly verifies that [PDFTextBoxControllerTests.swift](Tests/PreviewPDFTests/PDFTextBoxControllerTests.swift) contains `func test_fault_<id>_*` for every fault ID in `1 2 3 4 5 6 7 8 9a 9b 9c 9d 9e`. Never delete or rename these fault tests away from that pattern.

---

## 2. Fellow-Agent & Contributor Discipline

### Start With `Architecture.md` & Verify Against Code
- **Read [Architecture.md](Architecture.md) beforehand** to grasp the overall repository layout, target dependencies, and architectural invariants before diving into individual files.
- Always verify details against the actual source files, [Package.swift](Package.swift), and recent `git log` rather than trusting older notes (files under `documentation/` can lag behind recent refactors).
- Never cite symbols, file paths, or test results you did not directly observe.

### Respect Module & Layer Boundaries
- **Feature targets never import each other.** `PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, and `PreviewAI` depend **only** on `PreviewCore` and Apple frameworks. `PreviewApp` composes them together; `PreviewCLI` depends on `PreviewCore`, `PreviewPDF`, and `PreviewEPUB`.
- **Keep `PreviewCore` free of app-shell UI.** It houses domain models, SQLite persistence, pure layout/math calculators, file/link/search/OCR/preview services, and `WorkspaceScopeGate`—never `PreviewApp` views or window controllers.
- **Keep files modular with `+Feature.swift` extensions.** Follow the existing structure instead of creating monolithic files:
  - `Sources/PreviewApp/WorkspaceSession/WorkspaceSessionController+*.swift`
  - `Sources/PreviewApp/AppCoordination/AppCoordinator+*.swift`
  - `Sources/PreviewApp/Views/WorkspaceWindow/WorkspaceWindowView+*.swift`
  - `Sources/PreviewPDF/PDFCanvas/InteractivePDFView+*.swift`
  - `Sources/PreviewCore/Persistence/WorkspaceStore+*.swift`

### Dual Project Sync (`Package.swift` + `PreviewPlusPlus.xcodeproj`)
- SwiftPM automatically discovers `.swift` files under library targets and `Sources/PreviewCLI/`.
- **`PreviewPlusPlus.xcodeproj/project.pbxproj` manually lists files under `Sources/PreviewApp/`.** Whenever you add, rename, or remove a `.swift` file in `Sources/PreviewApp/`, update `PreviewPlusPlus.xcodeproj/project.pbxproj` in the same change so Xcode and `swift build` never diverge.

### Persistence, Security & Privacy Invariants
- **SQLite migrations**: The schema in [WorkspaceStore+Migrations.swift](Sources/PreviewCore/Persistence/WorkspaceStore+Migrations.swift) is currently at **v12**. Any schema change must add a forward-only, idempotent migration block (`addColumnIfMissing` / `CREATE TABLE IF NOT EXISTS`), insert the bumped `schema_version`, and include a round-trip reopen/migration test in `Tests/PreviewCoreTests/`.
- **WebKit security**: Preserve the offline Content Security Policy in [MarkdownHTMLRenderer.swift](Sources/PreviewMarkdown/MarkdownHTMLRenderer.swift) (block remote HTTP/HTTPS network loads by default).
- **AI & credentials**: Route any AI feature through `AIGatekeeper` ([PreviewAI.swift](Sources/PreviewAI/PreviewAI.swift)) so the `isAIEnabled` kill-switch is strictly enforced. Store secrets/API keys exclusively in the macOS **Keychain** (`Security`), never in SQLite or `UserDefaults`.

### Swift 6 Concurrency, Shortcuts & Diff Hygiene
- **Swift 6 strict concurrency**: Respect `@MainActor` isolation for AppKit, SwiftUI, and `PDFView` mutations. Prefer `Synchronization.Mutex`, actors, and structured concurrency over adding new `@unchecked Sendable` conformances or ad-hoc locks.
- **Shortcut hygiene**: Check [PreviewCommands.swift](Sources/PreviewApp/PreviewCommands.swift) and [README.md](README.md) before adding or modifying keyboard shortcuts to prevent collisions.
- **Scope discipline**: Keep diffs tightly scoped to the request. Do not edit `build/`, `dist/`, or `Casks/previewplusplus.rb` unless explicitly performing a release task.

---

## 3. Architecture & Build Quick Reference

### Targets (`Package.swift`)
| Target | Kind | Role |
| :--- | :--- | :--- |
| `PreviewCore` | Library | Models, `SQLiteDatabase`, `WorkspaceStore` (v12), `WorkspaceScopeGate`, `WorkspaceLinkIndex`, `GraphLayoutEngine`, `DocumentSearch`, `DocumentTextRecognition`, layout calculators |
| `PreviewPDF` | Library | `PDFDocumentEngine`, `PDFRedaction`, `PDFInkEraser`, `TextBoxController`, `ImageObjectController`, `InteractivePDFView`, `SignaturePadView` |
| `PreviewMarkdown` | Library | `MarkdownAutocompleteEngine`, `MarkdownSyntaxHighlighter`, `CodeSyntaxHighlighter`, `MarkdownHTMLRenderer`, offline MathJax/Mermaid, `EmbeddedPDF`, `MarkdownPDFConversion` |
| `PreviewEPUB` | Library | `EPUBDocumentEngine`, OPF/TOC parsers, extraction cache, `EPUBReaderView` |
| `PreviewImage` | Library | `ImageDocumentLoader`, `ImageViewerView`, `SelectableImageView` |
| `PreviewAI` | Library | `AIGatekeeper` kill-switch and provider boundaries |
| `PreviewApp` | Executable (`Preview++`) | SwiftUI + AppKit Liquid Glass shell, `AppCoordinator`, `WorkspaceSessionController`, `PreviewCommands`, UI views |
| `ppp` | Executable (`PreviewCLI`) | CLI binary (`Sources/PreviewCLI/`) |

Test targets: `PreviewCoreTests`, `PreviewPDFTests`, `PreviewAppTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewIntegrationTests`.

### Essential Commands
If `xcode-select` points to CommandLineTools instead of Xcode, prefix `swift` commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

```zsh
# Fast targeted test iteration
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter <TestName>

# Full test suite across all 7 test targets
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Release build check (matches GitHub Actions CI)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release

# Build Preview++.app + ppp CLI bundle locally into ./build/ without installing
./scripts/install.sh --build-only
```

---

## 4. Pre-Completion Checklist

Before finishing any task, verify:
- [ ] **User simplicity**: Reduces friction, keeps the UI uncluttered, and genuinely makes the user's life simpler.
- [ ] **Native first**: Used Apple frameworks directly; any custom logic has a verified reason and clean boundary.
- [ ] **Efficiency**: No main-thread blocking, unnecessary allocations, or noisy `@Observable` invalidations.
- [ ] **Module & project hygiene**: No cross-feature imports; `PreviewPlusPlus.xcodeproj` updated if `Sources/PreviewApp/` files changed; no unintended edits to `build/`, `dist/`, or `Casks/`.
- [ ] **Baseline & regression tests**: Checked for failing tests beforehand; adjacent behaviors checked; new behavior and regression cases covered by `XCTest`; CI fault tests intact.
- [ ] **Always check build & full tests after you are done**: Full `swift test` (zero failing tests so CI stays green) and `swift build -c release` actually ran and passed *after* the final edit. Report exact commands run and explicitly note any UI/visual checks not covered by automated tests.
