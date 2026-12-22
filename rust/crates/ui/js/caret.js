/** Window coordinates of a position in the editor, given in lines and UTF-16 units: [x, bottom]. */
export function caretPosition(layer, line, column) {
  const row = layer.children[line];
  if (!row) return [0, 0];
  const texts = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
  let left = column;
  for (let text = texts.nextNode(); text; text = texts.nextNode()) {
    if (left <= text.length) {
      const range = document.createRange();
      range.setStart(text, left);
      range.collapse(true);
      const bounds = range.getBoundingClientRect();
      return [bounds.left, bounds.bottom];
    }
    left -= text.length;
  }
  const bounds = row.getBoundingClientRect();
  return [bounds.left, bounds.bottom];
}
