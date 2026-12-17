# Preview++ PDF Dark Mode Spec

Status: draft. Target: Preview++ (Swift 6, SwiftUI/AppKit, PDFKit, macOS 15+, no third-party deps).

## 1. Goal

PDF with white page render dark in Preview++. Text stay **sharp at every zoom and Retina scale**. Toggle instant. Source file never modified.

## 2. Problem

First attempt used CIFilter on `PDFView` layer (`layer.filters` / `contentFilters` / `compositingFilter`). Result dark, but text blurry.

Likely cause: Core Animation rasterize layer at fixed scale, filter run on that bitmap. Zoom or backing-scale change leave soft pixels. Vector text lose vector sharpness.

## 3. Non-goals

- No edit of PDF content or export of inverted PDF. Export/print stay original white.
- No per-pixel image processing in v1.
- No scanned-PDF smart recolor in v1.
- No new dependency.

## 4. Requirements

| ID | Requirement |
| --- | --- |
| R1 | Dark toggle flip page look without reloading doc or losing scroll/page/zoom |
| R2 | Text sharp at all zoom levels, 1x and 2x displays. No layer rasterize of PDFView |
| R3 | Original file bytes untouched |
| R4 | Setting persist per app (default: follow system appearance, override possible) |
| R5 | Print and export ignore dark mode |
| R6 | Toggle cost under 1 frame for typical page, no visible stall on 500-page doc |
| R7 | Image handling option: see 6.3 (v1 = plain invert) |
| R8 | Annotations, highlights, search selection stay readable in dark |

## 5. Approach

Invert at **draw time inside page**, not on view layer. Draw happens in vector context at target scale, so output stay sharp.

Per-channel invert via difference blend with white:

```latex
C' = |C - 1| = 1 - C, \quad C \in [0,1]
```

White page (1,1,1) becomes black (0,0,0). Black text becomes white.

### 5.1 Components

- `DarkPDFPage: PDFPage` — override `draw(with:to:)`. Call `super`, then if dark on, fill page bounds white with `.difference`.
- `PDFDocumentDelegate.classForPage()` returns `DarkPDFPage.self`. Delegate set **before** pages accessed, strong ref kept.
- `DarkModeController` — owns state, persists setting, triggers redraw.
- Toolbar/menu toggle + keyboard shortcut.

### 5.2 Reference sketch

```swift
import PDFKit

final class DarkPDFPage: PDFPage {
    // Swift 6: guard shared state. Main-actor isolate or use atomic wrapper.
    nonisolated(unsafe) static var darkMode = false

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        super.draw(with: box, to: context)
        guard Self.darkMode else { return }
        context.saveGState()
        context.setBlendMode(.difference)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds(for: box))
        context.restoreGState()
    }
}

final class PageClassProvider: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { DarkPDFPage.self }
}
```

Load order matters:

```swift
let provider = PageClassProvider()      // keep strong ref (property of controller)
let doc = PDFDocument(url: url)
doc?.delegate = provider                 // before touching doc.page(at:)
pdfView.document = doc
```

## 6. Design details

### 6.1 Redraw on toggle

Flip flag, then force page redraw. Try in order:

1. `pdfView.documentView?.needsDisplay = true`
2. If cache stale: save `pdfView.currentPage` + `scaleFactor` + destination, reassign `pdfView.document`, restore.

Pick lightest that work. Document finding in implementation notes.

### 6.2 Background and chrome

- `pdfView.backgroundColor` = dark gray/black in dark mode, system color otherwise.
- Match sidebar thumbnail background. `PDFThumbnailView` should use same page class, so inherit invert. Verify.

### 6.3 Images

Plain invert turn photos into negatives, blue into orange. Difference-fill hit everything drawn, images included. True “leave images alone” in draw-time approach need content-stream parse or double-invert of image regions. Not trivial.

| Mode | Behavior | Cost |
| --- | --- | --- |
| B. Invert everything (v1) | Simple, photos become negatives | Zero |
| C. Invert + hue rotate 180 degrees | Restore approx hue | Needs pixel/filter step, blur risk |
| A. Leave images alone | Best look | Hard, needs masking |

Ship mode B first. Spike mode C only if no blur. Hue-preserving idea (not committed):

```latex
C' = M_{\text{hue}(180^\circ)} \, (1 - C)
```

### 6.4 Annotations

Annotations draw after page content, often outside `draw(with:to:)`. Test highlights, notes, selection. If not inverted or unreadable, add per-annotation color adjust in dark mode.

### 6.5 Fallback spike (if draw override not hit)

If PDFKit bypass `draw(with:to:)` on macOS 15 tiled path: overlay sibling `NSView` above `PDFView`, solid white layer with `compositingFilter = CIFilter(name: "CIDifferenceBlendMode")`. Overlay composite already-rendered tiles on GPU; not rasterize PDFView itself. **Unverified** — measure sharpness before adopting.

## 7. UI

- Toolbar toggle button (sun/moon SF Symbol).
- View menu item: “PDF Dark Mode”, shortcut TBD (avoid Raycast and AeroSpace conflicts).
- Settings: Appearance with `Follow system` / `Always light` / `Always dark`.
- State stored in `UserDefaults` key `pdfDarkMode`.

## 8. Edge cases

- PDF with non-white page background or colored fills: inverted too. Accept in v1.
- Scanned PDF (image only): invert work, quality equals image invert.
- Password-protected, encrypted doc: delegate set before unlock; verify class used after unlock.
- Multiple open documents: flag global in v1; per-doc later.
- Very large page: draw cost one extra fill, negligible.
- Swift 6 strict concurrency: static mutable flag need isolation plan; `PDFPage.draw` may call off main thread.

## 9. Test plan

- **Sharpness:** zoom 100%, 400%, 800% on text page, 1x and 2x display. Screenshot compare toggle on/off. No softening vs light mode. Key regression test (old bug).
- **State:** toggle keep page, scroll offset, zoom.
- **Docs:** text-only, math-heavy (LaTeX paper), photo-heavy, scanned, slide-deck, colored highlights.
- **Perf:** 500-page PDF, toggle, scroll fast. No hitch.
- **Export/print:** output white, unchanged.
- **Thumbnails + search highlights:** readable.

## 10. Acceptance criteria

1. Toggle on: white pages render black, text white, crisp at 800% zoom.
2. Toggle off: identical to current light render.
3. No `layer.filters`, `contentFilters`, or `shouldRasterize` on `PDFView`.
4. Source file hash unchanged after session.
5. Print/export unaffected.
6. CI build green on Swift 6 strict concurrency.

## 11. Open questions

- Does `draw(with:to:)` fire for all render paths on macOS 15 (tiles, thumbnails, print)?
- Best way to force PDFView redraw without reassigning document?
- Is image handling v1-worthy, or ship plain invert first?
- Global vs per-document setting?
- Keyboard shortcut choice.

## 12. Milestones

1. **Spike (small):** `DarkPDFPage` + delegate, hardcoded toggle. Verify sharpness. Answer open questions 1 and 2.
2. **Wire up:** toolbar, menu, settings, persistence, background color.
3. **Polish:** annotations, thumbnails, print/export guard.
4. **Optional:** image modes (C), per-doc setting.
