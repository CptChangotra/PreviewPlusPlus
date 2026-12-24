
// The text is on the page already. Now come formulas, diagrams and the tools of code blocks.
const page = document.querySelector("article");
for (const link of page.querySelectorAll("a[href]")) {
  if (!link.getAttribute("href").startsWith("#") || link.dataset.path !== undefined) link.removeAttribute("href");
}
await show(page, page.innerHTML, document.documentElement.dataset.theme === "dark");

page.addEventListener("click", (event) => {
  const button = event.target.closest?.(".copy-code");
  if (!button) return;
  // A page without an address has no other way to the clipboard.
  getSelection().selectAllChildren(button.parentElement.querySelector("pre"));
  if (document.execCommand("copy")) button.classList.add("copied");
  getSelection().removeAllRanges();
  setTimeout(() => button.classList.remove("copied"), 1500);
});
