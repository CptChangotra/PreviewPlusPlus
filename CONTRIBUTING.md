# Contributing to Preview++

Thank you for your interest in **Preview++**! You are free and welcome to contribute, open pull requests, and open issues.

> [!NOTE]
> **Maintainer Bandwidth**: The maintainer is a full-time student and is short on time. Please keep pull requests focused, use **Draft PRs** for work in progress, and **test thoroughly before marking a PR ready for review** so review cycles stay fast and smooth.  
> If you contribute well and keep a similar design philosophy as the maintainer in mind, you will be considered to be given the role of a maintainer.

---

## 1. How to Build Changes: Two Recommended Paths

### Practice Spec-Driven Development
If you use coding agents or LLMs, **write the specification and list every concrete implementation step by hand first**.
- **AI is just a syntax writer, not a decision maker.** You own the architecture, trade-offs, edge cases, file boundaries, and final review—never let an AI make unreviewed design or architectural decisions.
- Point your agent to [AGENTS.md](AGENTS.md) so it strictly follows Preview++'s engineering rules:
  - Apple-native APIs first (custom code only when native frameworks demonstrably fall short)
  - Zero third-party Swift package dependencies (`dependencies: []` in [Package.swift](Package.swift))
  - Efficiency (no main-thread blocking, minimal SwiftUI invalidation, low memory)
  - Proactive regression hunting and `XCTest` coverage

### Writing Code by Hand? Read `Architecture.md` First
- Always read through [Architecture.md](Architecture.md) first to understand Preview++'s module boundaries, data flow, and native-first patterns.
- Also check [AGENTS.md](AGENTS.md) for persistence/security invariants, `+Feature.swift` file organization, and the dual-project rule (any `.swift` file added, renamed, or removed under `Sources/PreviewApp/` must also be updated in `PreviewPlusPlus.xcodeproj/project.pbxproj`).

---

## 2. Pull Request Requirements

Every pull request must include the following before it is marked ready for review:

### 1. Before & After Photo or Video
- Attach a **before and after screenshot or screen recording** for any user-facing change (UI, interactions, annotations, Markdown rendering, split panes, themes, etc.).

### 2. How It Makes the User's Life Easier
- Clearly explain the **real-world user benefit**: what friction existed before, and how this change makes reading, annotating, or note-taking faster, simpler, or more reliable.

### 3. Justification for Any Architectural Change
- If your PR introduces an architectural change—such as a new module boundary, SQLite migration, concurrency pattern, custom AppKit/CoreGraphics fallback instead of an Apple framework, or state-management change—**explicitly explain why that specific architectural change was needed** and why existing patterns or native Apple APIs could not solve the problem cleanly.

### 4. Small, Focused Diffs
- Keep one feature or bug fix per PR.
- Avoid unrelated edits, and do not modify `build/`, `dist/`, or `Casks/previewplusplus.rb` unless explicitly working on a release task.

---

## 3. Testing & Pre-Review Verification

Never mark a PR as ready for review until you have verified everything locally:

1. **Check baseline tests beforehand**: run the existing test suite before making changes so pre-existing issues are caught early and CI stays green.
2. **Test new behavior and regressions**: add `XCTest` unit or integration tests covering both your new behavior and adjacent regression surfaces (independent vs. workspace windows, single vs. split panes, saved vs. untitled files, foreign vs. in-workspace files, undo/redo, and SQLite persistence). Keep CI's `test_fault_*` regression checks in [PDFTextBoxControllerTests.swift](Tests/PreviewPDFTests/PDFTextBoxControllerTests.swift) intact.
3. **Always run the full build and test suite after your final edit** (matching [.github/workflows/ci.yml](.github/workflows/ci.yml)):

```zsh
# Full test suite across all 7 test targets
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Release build check (CI parity)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release

# Optional: build Preview++.app + ppp locally into ./build/ to test the real app
./scripts/install.sh --build-only
```

*(If `xcode-select` already points to `/Applications/Xcode.app/Contents/Developer`, you can omit the `DEVELOPER_DIR=...` prefix.)*

4. **Test the live UI manually**: for visual or interactive changes, launch the built app and verify Light & Dark mode, **Reduce Transparency**, **Increase Contrast**, keyboard shortcuts, split panes, and undo/redo behavior.

---

## 4. Opening Issues

You are always welcome to open issues for bugs or feature ideas:
- **Bug reports**: include your macOS version, Preview++ version, exact steps to reproduce, expected vs. actual behavior, and a screenshot or short video if visual.
- **Feature requests**: describe the user workflow pain point and how the proposed idea makes daily study or document work easier.

---

## 5. Ready-for-Review PR Checklist

Before clicking **Ready for review**, confirm:
- [ ] **Before & After media** attached (photo or video for any user-facing change).
- [ ] **User impact explained** (how this makes the user's life easier).
- [ ] **Architectural rationale included** (if any architectural change was made, why that specific change was required).
- [ ] **Spec-driven / architecture-aligned**: followed a hand-written step-by-step spec (if using AI) or [Architecture.md](Architecture.md), and respected [AGENTS.md](AGENTS.md).
- [ ] **Thoroughly tested**: new + regression `XCTest` cases added, manual UI checks performed, and both `swift test` and `swift build -c release` passed *after* the final edit.
