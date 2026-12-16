## Summary
<!-- Briefly describe what this PR does. -->

## How This Makes the User's Life Easier
<!-- Explain the real-world user benefit or friction removed. -->

## Before & After (Photo or Video)
<!-- Required for any user-facing change. Paste screenshots or screen recordings below. -->
| Before | After |
| --- | --- |
| | |

## Architectural Change Rationale (if applicable)
<!-- If this PR changes module boundaries, SQLite schema, concurrency, or adds a custom fallback over an Apple framework, explain why this specific change was needed. -->

## Testing & Pre-Review Checklist
- [ ] Checked baseline tests beforehand
- [ ] Added/updated `XCTest` coverage for new behavior and regressions
- [ ] Ran `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` after final edit (all passing)
- [ ] Ran `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release` after final edit
- [ ] Manually verified interactive UI flows (Light/Dark mode, Reduce Transparency, Increase Contrast, split panes, undo/redo)
- [ ] Read [CONTRIBUTING.md](../CONTRIBUTING.md) and [AGENTS.md](../AGENTS.md)
