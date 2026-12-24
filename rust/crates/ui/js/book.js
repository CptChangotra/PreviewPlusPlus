// Works on the page of a book from outside (Swift: EPUBPaginationScript.swift and revealText in
// EPUBReaderView.swift).
//
// Nothing that comes with a book ever runs. Its page lies in a frame, and this script of the app
// sets the look, finds and marks passages, and tells what the reader does.

const XHTML = "http://www.w3.org/1999/xhtml";
const MARK = "mark.pp-mark";

// The numbers of NodeFilter, which belongs to each page of its own.
const [TEXT, ACCEPT, REJECT] = [4, 1, 2];

/** Above a place that one comes back to. */
const ABOVE = 24;
/** One press of an arrow key. */
const STEP = 48;
/** How long a passage stays framed after a jump to it, in milliseconds. */
const FLASH = 900;
/** A note that is put on a word reaches this far. */
const LONGEST_NOTE = 48;

const isElement = (node) => node?.nodeType === 1;
const isText = (node) => node?.nodeType === 3;
const limit = (value, least, most) => Math.min(most, Math.max(least, value));

/**
 * The words of a page as one text, with the places they come from.
 */
class Corpus {
  constructor(root, accepts = () => true) {
    const page = root.ownerDocument;
    const walker = page.createTreeWalker(root, TEXT, (node) => (accepts(node) ? ACCEPT : REJECT));
    this.page = page;
    this.parts = [];
    this.text = "";
    while (walker.nextNode()) {
      const node = walker.currentNode;
      this.parts.push({ node, start: this.text.length, end: this.text.length + node.length });
      this.text += node.data;
    }
  }

  /** Where a range starts and ends in the text. */
  offsets(range) {
    const at = (container, offset) => {
      const part = this.parts.find(({ node }) => node === container);
      return part ? part.start + offset : null;
    };
    const { startContainer, startOffset, endContainer, endOffset } = range;
    let start = at(startContainer, startOffset);
    let end = at(endContainer, endOffset);
    // Three clicks select a whole paragraph: from an element, not a word, to right before the next one.
    start ??= this.parts.find(({ node }) => range.comparePoint(node, 0) >= 0)?.start ?? this.text.length;
    end ??= this.parts.findLast(({ node }) => range.comparePoint(node, node.length) <= 0)?.end ?? 0;
    while (end > start && !this.text[end - 1].trim()) end -= 1;
    return end > start ? [start, end] : null;
  }

  range([start, end]) {
    const first = this.parts.find((part) => part.end > start);
    const last = this.parts.find((part) => part.end >= end);
    if (!first || !last || end <= start) return null;
    const range = this.page.createRange();
    range.setStart(first.node, Math.max(0, start - first.start));
    range.setEnd(last.node, Math.max(0, end - last.start));
    return range;
  }
}

/** The way from the page's body to a place, such as `epubcfi(/4!2/0:17)`. */
function addressOf(body, node, offset) {
  if (!body.contains(node)) return null;
  const steps = [];
  for (let step = node; step !== body; step = step.parentNode) {
    steps.unshift([...step.parentNode.childNodes].indexOf(step));
  }
  return `epubcfi(/4!${steps.join("/")}:${offset})`;
}

function placeOf(body, address) {
  const [, steps, offset] = /^epubcfi\([^!]*!([\d/]*)(?::(\d+))?\)$/.exec(address ?? "") ?? [];
  if (steps === undefined) return null;
  let node = body;
  for (const step of steps.split("/").filter(Boolean)) {
    node = node.childNodes[Number(step)];
    if (!node) return null;
  }
  return { node, offset: limit(Number(offset ?? 0), 0, isText(node) ? node.length : node.childNodes.length) };
}

/** One chapter on the screen. */
export class Reader {
  /** `tell` gets each message as JSON and answers whether the app has taken care of it. */
  constructor(frame, tell) {
    this.frame = frame;
    this.page = frame.contentDocument;
    this.window = frame.contentWindow;
    this.tell = (message) => tell(JSON.stringify(message));
    this.setup = null;
    this.ratio = 0;
    this.isRestoring = false;
    this.wasHidden = false;
    this.isClosed = false;
    this.report = null;
    this.listen();
  }

  /** The page is about to go. */
  close() {
    this.isClosed = true;
    clearTimeout(this.report);
    this.showing.disconnect();
  }

  get scroller() {
    return this.page.scrollingElement ?? this.page.documentElement;
  }

  get scrollable() {
    return Math.max(0, this.scroller.scrollHeight - this.window.innerHeight);
  }

  // The look

  /** Puts everything on the page as `setup` says. The reader stays at the same words. */
  apply(json) {
    const setup = JSON.parse(json);
    const before = this.setup;
    this.setup = setup;
    if (!this.page.body) return;
    const isReflowed = before?.layout !== setup.layout;
    // Only colours, tools or marks are different: the page must not move at all.
    if (before && !isReflowed && !setup.target) {
      const { scrollX, scrollY } = this.window;
      this.style(setup.style);
      this.showMarks();
      if (Math.abs(this.window.scrollY - scrollY) > 0.5) this.window.scrollTo(scrollX, scrollY);
      return;
    }
    const anchor = before && !setup.target && this.window.scrollY > 1 ? this.firstVisible() : null;
    const top = anchor?.getBoundingClientRect().top;
    const linked = before ? "" : this.takeFragment();
    this.style(setup.style);
    for (const element of [this.page.documentElement, this.page.body]) {
      const isRoot = element !== this.page.body;
      element.style.setProperty("height", "auto", "important");
      element.style.setProperty("max-height", "none", "important");
      element.style.setProperty("overflow-y", isRoot ? "auto" : "visible", "important");
      if (isRoot) element.style.setProperty("overflow-x", "hidden", "important");
    }
    this.showMarks();
    if (setup.target) {
      this.goTo(setup.target);
    } else if (anchor) {
      this.window.scrollBy(0, anchor.getBoundingClientRect().top - top);
    } else if (linked) {
      this.goToFragment(linked);
    }
    this.ratio = this.scrollable > 0 ? limit(this.window.scrollY / this.scrollable, 0, 1) : 0;
    this.tellPlace();
  }

  style(css) {
    let style = this.page.getElementById("pp-style");
    if (!style) {
      style = this.page.createElementNS(XHTML, "style");
      style.id = "pp-style";
      (this.page.head ?? this.page.documentElement).append(style);
    }
    if (style.textContent !== css) style.textContent = css;
  }

  // Places

  goTo({ address, scrolled, ratio }) {
    if (scrolled !== null && scrolled <= this.scrollable + ABOVE) {
      return this.window.scrollTo(0, Math.min(scrolled, this.scrollable));
    }
    const place = placeOf(this.page.body, address);
    if (place) {
      const range = this.page.createRange();
      if (isText(place.node)) range.setStart(place.node, place.offset);
      else range.selectNodeContents(place.node);
      return this.scrollBelowControls(range.getBoundingClientRect().top);
    }
    this.window.scrollTo(0, Math.round(limit(ratio, 0, 1) * this.scrollable));
  }

  /**
   * The part of the page that the link to it names. The style moves the text after the page has
   * gone there. While the address still names it, WebKit can go back there after any layout.
   */
  takeFragment() {
    const { hash, pathname } = this.window.location;
    if (hash) this.window.history.replaceState(null, "", pathname);
    return decodeURIComponent(hash.slice(1));
  }

  returnTo(target) {
    this.goTo(JSON.parse(target));
    this.tellPlace();
  }

  /** Shows the part of a chapter that a link names. */
  goToFragment(name) {
    const top = this.topOf(name);
    if (top !== null) this.window.scrollTo(0, top);
  }

  /** How far to scroll for that part, if there is one. */
  topOf(name) {
    if (["", "top"].includes(name.toLowerCase())) return 0;
    const target = this.page.getElementById(name) ?? this.page.getElementsByName?.(name)[0];
    return target ? this.belowControls(target.getBoundingClientRect().top) : null;
  }

  scrollBelowControls(top) {
    this.window.scrollTo(0, this.belowControls(top));
  }

  belowControls(top) {
    return limit(Math.round(this.window.scrollY + top - ABOVE - this.setup.inset), 0, this.scrollable);
  }

  /** The first words that no control covers. */
  firstVisible() {
    const words = new Corpus(this.page.body, (node) => node.data.trim() !== "").parts;
    const { innerWidth, innerHeight } = this.window;
    const range = this.page.createRange();
    const isVisible = ({ node }) => {
      range.selectNodeContents(node);
      const { width, height, left, right, top, bottom } = range.getBoundingClientRect();
      const isThere = width > 0 || height > 0;
      return isThere && right > 0 && left < innerWidth && bottom > this.setup.inset && top < innerHeight;
    };
    const node = (words.find(isVisible) ?? words[0])?.node;
    if (!node) return null;
    range.setStart(node, 0);
    range.setEnd(node, Math.min(1, node.length));
    return range;
  }

  tellPlace() {
    if (this.isClosed || this.isHidden || !this.page.body) return;
    const first = this.firstVisible();
    this.tell({
      type: "place",
      address: first && addressOf(this.page.body, first.startContainer, 0),
      scrolled: Math.max(0, this.window.scrollY),
      ratio: this.scrollable > 0 ? limit(this.window.scrollY / this.scrollable, 0, 1) : 0,
    });
  }

  /** What a key does that scrolls. Returns whether it was one. */
  scrollWith(key, alt) {
    const screen = Math.max(100, this.window.innerHeight - ABOVE - this.setup.inset);
    const by = {
      ArrowDown: alt ? screen : STEP,
      ArrowUp: alt ? -screen : -STEP,
      PageDown: alt ? screen / 2 : screen,
      PageUp: alt ? -screen / 2 : -screen,
      Home: -Infinity,
      End: Infinity,
    }[key];
    if (by === undefined || this.scrollable === 0) return false;
    this.window.scrollTo(0, limit(this.window.scrollY + by, 0, this.scrollable));
    return true;
  }

  // Marks

  showMarks() {
    this.removeMarks();
    // All places are read first. Wrapping words into a mark changes the ways to the others.
    const corpus = new Corpus(this.page.body);
    const places = this.setup.marks.map((mark) => [mark, this.placeOfMark(mark, corpus)]);
    for (const [mark, place] of places) {
      const range = place && new Corpus(this.page.body).range(place);
      if (range) this.wrap(range, mark);
    }
  }

  removeMarks() {
    const marks = this.page.body.querySelectorAll(MARK);
    for (const mark of marks) mark.replaceWith(...mark.childNodes);
    if (marks.length > 0) this.page.body.normalize();
  }

  placeOfMark({ start, end, quote }, corpus) {
    const [from, to] = [start, end].map((address) => placeOf(this.page.body, address));
    if (from && to) {
      const range = this.page.createRange();
      range.setStart(from.node, from.offset);
      range.setEnd(to.node, to.offset);
      const place = !range.collapsed && corpus.offsets(range);
      if (place) return place;
    }
    // The book is a different edition. Its words are likely still the same.
    const words = quote.trim();
    const at = words ? corpus.text.indexOf(words) : -1;
    return at < 0 ? null : [at, at + words.length];
  }

  wrap(range, { id, kind, background, line }) {
    const { startContainer, startOffset, endContainer, endOffset } = range;
    const root = range.commonAncestorContainer;
    const isShown = (node) => node.length > 0 && !node.parentElement.closest("script, style");
    const words = isText(root) ? [root] : new Corpus(root, isShown).parts.map(({ node }) => node);
    for (const node of words.filter((node) => range.intersectsNode(node))) {
      const part = this.page.createRange();
      part.setStart(node, node === startContainer ? startOffset : 0);
      part.setEnd(node, node === endContainer ? endOffset : node.length);
      if (part.collapsed) continue;
      const mark = this.page.createElementNS(XHTML, "mark");
      mark.className = "pp-mark";
      mark.dataset.id = id;
      mark.dataset.kind = kind;
      mark.style.setProperty("--pp-mark", background);
      mark.style.setProperty("--pp-mark-line", line);
      part.surroundContents(mark);
    }
  }

  /** A passage as it is kept: in ways that lead through the page without any marks. */
  passage(range) {
    const quote = range?.toString().trim();
    const place = quote && new Corpus(this.page.body).offsets(range);
    if (!place) return null;
    this.removeMarks();
    const plain = new Corpus(this.page.body).range(place);
    const address = (node, offset) => addressOf(this.page.body, node, offset);
    const passage = plain && {
      start: address(plain.startContainer, plain.startOffset),
      end: address(plain.endContainer, plain.endOffset),
      quote,
    };
    this.showMarks();
    return passage;
  }

  get selected() {
    const selection = this.page.getSelection();
    return selection?.rangeCount > 0 && selection.toString().trim() ? selection : null;
  }

  selectedText() {
    return this.selected?.toString() ?? "";
  }

  /** The selected passage as JSON, or nothing. It is not selected any more then. */
  takeSelection() {
    const selection = this.selected;
    const passage = selection && this.passage(selection.getRangeAt(0));
    if (!passage) return undefined;
    selection.removeAllRanges();
    return JSON.stringify(passage);
  }

  /** The words at the start of what was clicked, for a note without a selection. */
  noteAt(target) {
    const block = target.closest("p, li, blockquote, h1, h2, h3, h4, h5, h6, td, th, div") ?? this.page.body;
    const node = new Corpus(block, (node) => node.data.trim() !== "").parts[0]?.node;
    if (!node) return null;
    const words = node.data.trim();
    const start = node.data.indexOf(words);
    const range = this.page.createRange();
    range.setStart(node, start);
    range.setEnd(node, start + Math.min(words.length, LONGEST_NOTE));
    return this.passage(range);
  }

  /** Returns whether the mark is in this chapter. */
  showMark(id) {
    const marks = [...this.page.querySelectorAll(MARK)].filter((mark) => mark.dataset.id === id);
    marks[0]?.scrollIntoView({ behavior: "smooth", block: "center" });
    for (const mark of marks) mark.dataset.flash = "true";
    setTimeout(() => marks.forEach((mark) => delete mark.dataset.flash), FLASH);
    return marks.length > 0;
  }

  /** Selects the `nth` place with these words. The spaces between them may be any. */
  showWords(words, nth) {
    const corpus = new Corpus(this.page.body, (node) => !node.parentElement.closest("script, style, [hidden]"));
    const plain = (part) => part.replace(/[.+*?^${}()|[\]\\]/g, "\\$&");
    const pattern = words.trim().split(/\s+/).map(plain).join("\\s*");
    if (!pattern) return;
    const matches = [...corpus.text.matchAll(new RegExp(pattern, "gu"))];
    const match = matches[nth] ?? matches[0];
    const range = match && corpus.range([match.index, match.index + match[0].length]);
    if (!range) return;
    const selection = this.page.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    range.startContainer.parentElement.scrollIntoView({ block: "center" });
  }

  // What the reader does

  /**
   * Files from other programs are meant for the app, not for the page. The frame lets the pointer
   * through for the rest of the drag, in which nothing but drag events happen.
   */
  letThrough(event) {
    if (!event.dataTransfer?.types.includes("Files")) return;
    event.preventDefault();
    const { style, ownerDocument } = this.frame;
    style.pointerEvents = "none";
    ownerDocument.addEventListener("pointermove", () => (style.pointerEvents = ""), { once: true });
  }

  /** The app follows the pointer as well, for what opens at the edges of the window. */
  passOn({ clientX, clientY, buttons }) {
    const { left, top } = this.frame.getBoundingClientRect();
    const place = { clientX: clientX + left, clientY: clientY + top, buttons, bubbles: true };
    this.frame.dispatchEvent(new PointerEvent("pointermove", place));
  }

  listen() {
    const { page, window } = this;
    page.addEventListener("mousedown", () => {
      // Menus of the app close, and the pane becomes the current one.
      this.frame.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    page.addEventListener("pointermove", (event) => this.passOn(event));
    for (const name of ["dragenter", "dragover"]) page.addEventListener(name, (event) => this.letThrough(event));
    window.addEventListener("mouseup", (event) => this.released(event));
    page.addEventListener("click", (event) => this.clicked(event));
    window.addEventListener("scroll", () => this.scrolled(), { passive: true });
    window.addEventListener("resize", () => this.resized());
    this.showing = new ResizeObserver(() => this.hiddenOrShown());
    this.showing.observe(this.frame);
  }

  released({ target }) {
    if (!this.setup || !isElement(target)) return;
    const { tool } = this.setup;
    if (tool && this.selected) {
      const passage = this.passage(this.selected.getRangeAt(0));
      if (passage) {
        this.page.getSelection().removeAllRanges();
        this.tell({ type: "passage", ...passage });
      }
      return;
    }
    if (tool === "note" && !target.closest(`${MARK}, a, button, input`)) {
      const passage = this.noteAt(target);
      if (passage) return this.tell({ type: "passage", ...passage });
    }
    const mark = target.closest(MARK);
    if (mark && !this.selected) this.tell({ type: "mark", id: mark.dataset.id });
  }

  clicked(event) {
    const link = isElement(event.target) ? event.target.closest("a[href], area[href]") : null;
    if (!link) return;
    const { protocol, origin, pathname, hash, href } = new URL(link.getAttribute("href"), this.page.baseURI);
    if (["http:", "https:"].includes(protocol) && origin === location.origin) {
      const fragment = decodeURIComponent(hash.slice(1));
      if (pathname === this.window.location.pathname) {
        event.preventDefault();
        const top = this.topOf(fragment);
        if (top === null || Math.abs(top - this.window.scrollY) < 2) return;
        // "Back" returns to where the link was, so the app hears about that before the page moves.
        this.tell({ type: "jump" });
        this.window.scrollTo(0, top);
        this.tellPlace();
        return;
      }
      this.tellPlace();
      if (this.tell({ type: "link", path: decodeURIComponent(pathname), fragment })) {
        event.preventDefault();
      }
      return;
    }
    // A book does not replace itself with a website.
    event.preventDefault();
    this.tell({ type: "website", address: href });
  }

  /** While another tab is in front. The page is then without a size and jumps to its start. */
  get isHidden() {
    return this.frame.getClientRects().length === 0;
  }

  hiddenOrShown() {
    if (this.isHidden) this.wasHidden = true;
    else if (this.wasHidden) {
      this.wasHidden = false;
      this.resized();
    }
  }

  scrolled() {
    if (this.isHidden || this.wasHidden) return;
    if (!this.isRestoring && this.scrollable > 0) this.ratio = limit(this.window.scrollY / this.scrollable, 0, 1);
    this.report ??= setTimeout(() => {
      this.report = null;
      this.tellPlace();
    }, 120);
  }

  /** Another width breaks the lines elsewhere. The reader stays as far down as before. */
  resized() {
    if (this.isHidden || this.ratio <= 0) return;
    this.isRestoring = true;
    requestAnimationFrame(() => {
      this.window.scrollTo(0, Math.round(this.ratio * this.scrollable));
      requestAnimationFrame(() => (this.isRestoring = false));
    });
  }
}
