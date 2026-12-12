## 5a. Auto-Fit Text Box (content-driven sizing)

### Goal
Box border follows text content while typing. No manual resize needed for normal use. Behavior matches Apple Preview. Agent verifies Preview behavior side by side first and records findings in AUDIT.md before coding.

### Sizing modes (per box)
- **auto**: width fixed, height follows content (grows AND shrinks). Default for boxes created by click.
- **fixed**: size set by user drag-resize. Height grows on overflow only, never shrinks. Entered on any manual handle drag.
- **drag-created** (click-drag on create): starts `fixed` at dragged size, grows on overflow.
- Optional: width-auto for single-line click-created box (grows right until page edge). Only if Preview does this. Agent decides after Preview check, documents it.

Mode lives in the draft. Persist via private annotation key (e.g. `/PPPAutoSize`) only if it survives PDFKit save/reopen (verify, like AUDIT /DA test). If not, loaded boxes default to `fixed` (grow-only).

### Measurement (native only)
- Use `NSLayoutManager` + `NSTextContainer` of the overlay `NSTextView`. Content size = `usedRect(for: textContainer)`.
- Add: `textContainerInset`, `lineFragmentPadding` x2, border width.
- No `String.size`, no character-count guesses, no hardcoded padding.
- Container width = box width minus insets. Re-layout then measure. Ceil to pixel.
- Final height = max(contentHeight, minHeight). minHeight = one line of current font plus insets.

### Triggers (re-fit on all)
- Each text change, incl. IME marked text, paste, undo/redo of text.
- Font family, size, weight change from Font Panel.
- Alignment change, border width change.
- Manual width resize (re-wrap, then re-fit height in auto mode).
- Zoom or page rotation: recompute display only, never alter stored bounds.

### Rules
- Resize touches DRAFT bounds only. Annotation changes once, at `commit()`. No per-keystroke annotation write (faults 2, 4, 9e).
- Anchor top-left (PDF coords: keep top edge fixed, change origin.y). Text does not jump.
- Clamp to `page.bounds(for:)` (fault 6). If box would pass bottom/right edge: stop growing, text scrolls inside the editor, no overflow outside page. Do not push box off-page.
- Loaded boxes (Acrobat, Preview): never shrink or resize on open. Resize only if user edits text/font AND content overflows. Text-only fix with no overflow = bounds byte-identical (keeps fault 2 test green).
- Dirty = snapshot diff, now incl. bounds. Typing then reverting to original text and original size = not dirty.
- Undo: text edits in one session = one undo step incl. resulting bounds change. No separate undo step per auto-resize.
- Appearance stream regenerated on commit with final bounds.
- Selection handles and overlay follow border live while typing. No flicker, no lag one frame behind. Respect Reduce Motion: no animation on resize when on. Otherwise instant, no easing.
- Empty text: box keeps min size while editing. Empty at commit = removed (fault 4).

### Edge cases
- Very long unbroken word/URL: wrap by character, never exceed box width.
- Mixed scripts, RTL, emoji, tall fonts (Zapfino, CJK): measurement from layout manager covers it, test them.
- Rotated pages 90/180/270: grow direction follows visual top-left anchor.
- Justified and centered alignment: no width change from alignment.
- Missing font fallback: measure with fallback font actually used.

### Tests (named `test_autofit_<n>_...`)
1. Type 1 to 20 lines: height matches `usedRect` + insets, exact.
2. Delete lines in auto box: height shrinks. Same in fixed box: height stays.
3. Change font size 12 -> 36 -> 8: height tracks, no stale size.
4. Manual drag resize flips mode to fixed. Later typing grows only.
5. Box near page bottom/right: growth clamped, no part outside page, text scrolls.
6. Acrobat-made box, fix typo, no overflow: only `/Contents` differs, bounds unchanged.
7. Same box, add text until overflow: grows, commit writes new `/Rect`, appearance regenerated.
8. Undo after growing session: restores text AND bounds in one step. Redo same.
9. Type then retype original: dirty false.
10. Rotated pages x4, zoom 25% to 800%: stored bounds identical at all zoom levels.
11. IME marked text (e.g. Japanese): box fits marked text live.
12. Reduce Motion on: no animation.
13. Save, reopen in PDFKit, Apple Preview, Acrobat/Chrome: border encloses text, no clipping, no extra blank space beyond insets.

### Done when
- Tests 1 to 13 green. Section 6 settings checklist still 100%.
- Preview parity notes (mode behavior, width growth, shrink rules) written in AUDIT.md.
- Interop checks (test 13) logged. AUDIT still lists Apple Preview, Acrobat, Chrome as pending, so agent must close those.