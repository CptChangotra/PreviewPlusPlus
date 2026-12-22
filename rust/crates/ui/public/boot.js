import start from "/ui.js";

start({ module_or_path: "/ui_bg.wasm" }).catch((error) => {
  console.error(error);
  document.body.textContent = `The app could not start: ${error.message}`;
});
