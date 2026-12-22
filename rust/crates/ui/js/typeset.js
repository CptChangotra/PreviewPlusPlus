// Puts rendered notes on the page, with their math and diagrams.
//
// MathJax and Mermaid are large, so each is loaded the first time a note needs it.

const scripts = new Map();

function load(path) {
  if (!scripts.has(path)) {
    scripts.set(path, new Promise((resolve, reject) => {
      const script = document.createElement("script");
      script.src = path;
      script.onload = resolve;
      script.onerror = () => reject(new Error(`${path} is missing`));
      document.head.append(script);
    }));
  }
  return scripts.get(path);
}

// Typing changes one formula at a time. The others come from here.
const formulas = new Map();
const pictures = new Map();
const MAX_KEPT = 2000;

function keep(cache, key, value) {
  if (cache.size > MAX_KEPT) cache.clear();
  cache.set(key, value);
  return value;
}

async function typesetMath(root) {
  const places = [...root.querySelectorAll(".math-inline, .math-display")];
  if (places.length === 0) return;
  if (!window.MathJax) {
    window.MathJax = { startup: { typeset: false }, svg: { fontCache: "none" }, options: { enableMenu: false } };
  }
  await load("/vendor/mathjax-tex-svg.js");
  await window.MathJax.startup.promise;
  if (!document.getElementById("MJX-SVG-styles")) document.head.append(window.MathJax.svgStylesheet());
  for (const place of places) {
    const display = place.classList.contains("math-display");
    const source = place.textContent;
    const key = `${display}${source}`;
    try {
      const formula = formulas.get(key)
        ?? keep(formulas, key, await window.MathJax.tex2svgPromise(source, { display }));
      place.replaceChildren(formula.cloneNode(true));
    } catch (error) {
      // The source stays readable.
      console.error(error);
    }
  }
}

let drawn = 0;

async function drawDiagrams(root, dark) {
  const places = [...root.querySelectorAll("pre.diagram")];
  if (places.length === 0) return;
  await load("/vendor/mermaid.min.js");
  window.mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: dark ? "dark" : "neutral" });
  for (const place of places) {
    const source = place.textContent;
    const key = `${dark}${source}`;
    const figure = document.createElement("figure");
    try {
      const svg = pictures.get(key)
        ?? keep(pictures, key, (await window.mermaid.render(`diagram-${++drawn}`, source)).svg);
      figure.className = "diagram";
      figure.innerHTML = svg;
    } catch (error) {
      document.getElementById(`ddiagram-${drawn}`)?.remove();
      figure.className = "diagram problem";
      figure.textContent = `This diagram has a mistake: ${error.message}`;
    }
    place.replaceWith(figure);
  }
}

// Replaces only the blocks that changed, so that nothing flickers or jumps while typing.
function update(container, content) {
  const before = [...container.childNodes];
  const after = [...content.childNodes];
  let start = 0;
  while (start < before.length && start < after.length && before[start].isEqualNode(after[start])) start++;
  let end = 0;
  while (
    end < before.length - start && end < after.length - start
    && before[before.length - 1 - end].isEqualNode(after[after.length - 1 - end])
  ) end++;
  const next = before[before.length - end] ?? null;
  for (const node of before.slice(start, before.length - end)) node.remove();
  for (const node of after.slice(start, after.length - end)) container.insertBefore(node, next);
}

const turns = new WeakMap();

/** Shows `html`, which the server has sanitised. A newer call overtakes an older one. */
export async function show(container, html, dark) {
  const turn = (turns.get(container) ?? 0) + 1;
  turns.set(container, turn);
  const draft = document.createElement("template");
  draft.innerHTML = html;
  const results = await Promise.allSettled([typesetMath(draft.content), drawDiagrams(draft.content, dark)]);
  for (const result of results) if (result.status === "rejected") console.error(result.reason);
  if (turns.get(container) === turn) update(container, draft.content);
}
