// The block that Vim has for a cursor.

import { caretBounds, placeOf } from "./editor.js";

/** Above this width it is no letter, but a line break or something that stands for more text. */
const MAX_WIDTH = 80;

/** The letter between two positions: its bounds in the window, and the element it stands in. */
function letterOf(editor, start, end) {
  const range = document.createRange();
  const [node, offset] = placeOf(editor, end);
  range.setStart(...placeOf(editor, start));
  range.setEnd(node, offset);
  // At the start of a wrapped row there is an empty rectangle at the end of the row above.
  const wider = (best, next) => (next.width > (best?.width ?? 0) ? next : best);
  const bounds = [...range.getClientRects()].reduce(wider, null);
  return { bounds, text: range.toString(), element: node.nodeType === Node.TEXT_NODE ? node.parentElement : node };
}

export function placeBlock(block, editor, start, end) {
  // Hidden, it has no place to measure from.
  block.style.display = "block";
  const isBreak = start[0] === end[0] && start[1] === end[1];
  const letter = isBreak ? null : letterOf(editor, start, end);
  const isLetter = letter?.bounds && letter.bounds.width >= 3 && letter.bounds.width <= MAX_WIDTH;
  const look = getComputedStyle(letter?.element ?? editor.children[start[0]] ?? editor);
  const size = parseFloat(look.fontSize);
  let [left, top, width, height] = [0, 0, size / 2, size * 1.2];
  if (isLetter) {
    ({ left, top, width, height } = letter.bounds);
  } else {
    const [caret, above, below] = caretBounds(editor, start);
    // An empty line is higher than a letter.
    [left, top] = [caret, (above + below - height) / 2];
  }
  const base = block.offsetParent?.getBoundingClientRect();
  if (!base) return hideBlock(block);
  block.textContent = isLetter ? letter.text : "";
  Object.assign(block.style, {
    left: `${left - base.left}px`,
    top: `${top - base.top}px`,
    width: `${width}px`,
    height: `${height}px`,
    lineHeight: `${height}px`,
    fontFamily: look.fontFamily,
    fontSize: look.fontSize,
    fontStyle: look.fontStyle,
    fontWeight: look.fontWeight,
  });
  // It stays visible while it moves, and blinks from there.
  for (const blink of block.getAnimations()) blink.currentTime = 0;
}

export function hideBlock(block) {
  block.style.display = "none";
}
