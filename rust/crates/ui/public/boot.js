// Both are on their way at once. A preload in index.html would do the same in other browsers, but
// WebKit then fetches the program a second time.
const program = fetch("/ui_bg.wasm");

import("/ui.js").then(({ default: start }) => start({ module_or_path: program })).catch((error) => {
  console.error(error);
  document.body.textContent = `The app could not start: ${error.message}`;
});
