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

async function loadMathJax() {
  if (!window.MathJax) {
    window.MathJax = { startup: { typeset: false }, svg: { fontCache: "none" }, options: { enableMenu: false } };
  }
  await load("/vendor/mathjax-tex-svg.js");
  await window.MathJax.startup.promise;
  if (!document.getElementById("MJX-SVG-styles")) document.head.append(window.MathJax.svgStylesheet());
}

/** The picture of a formula, or nothing if that is impossible. */
async function pictureOf(source, display) {
  const key = `${display}${source}`;
  try {
    const formula = formulas.get(key)
      ?? keep(formulas, key, await window.MathJax.tex2svgPromise(source, { display }));
    return formula.cloneNode(true);
  } catch (error) {
    console.error(error);
  }
}

// MathJax remembers the labels of all formulas it has seen, also of those from before a change.
// So those of a note are drawn together and from scratch, first the ones that give labels.
const GIVES_LABEL = /\\label\b/;
const MENTIONS_LABEL = /\\(?:eq)?ref\b/;
let labelled = Promise.resolve();

function drawLabelled(places) {
  const isGiver = (place) => GIVES_LABEL.test(place.textContent);
  const ordered = [...places.filter(isGiver), ...places.filter((place) => !isGiver(place))];
  const draw = async () => {
    window.MathJax.texReset();
    for (const place of ordered) {
      const display = place.classList.contains("math-display");
      place.replaceChildren(await window.MathJax.tex2svgPromise(place.textContent, { display }));
    }
  };
  // One note after the other, so that they do not mix up their labels.
  labelled = labelled.then(draw).catch(console.error);
  return labelled;
}

async function typesetMath(root) {
  const all = [...root.querySelectorAll(".math-inline, .math-display")];
  if (all.length === 0) return;
  await loadMathJax();
  const hasLabel = (place) => GIVES_LABEL.test(place.textContent) || MENTIONS_LABEL.test(place.textContent);
  const withLabels = all.filter(hasLabel);
  if (withLabels.length > 0) await drawLabelled(withLabels);
  for (const place of all.filter((place) => !withLabels.includes(place))) {
    const picture = await pictureOf(place.textContent, place.classList.contains("math-display"));
    if (picture) place.replaceChildren(picture);
  }
}

// What a place shows, because lists use their rows again for something else.
const shown = new WeakMap();
// For so many milliseconds the page may stand still to draw pictures.
const MAX_BUSY = 12;

/** Lets the page show what it has so far and take what was typed. */
const breathe = () => new Promise((resolve) => {
  requestAnimationFrame(() => setTimeout(resolve));
  // Covered windows get hardly any frames.
  setTimeout(resolve, 30);
});

/** Draws the LaTeX in the `data-latex` of all elements below `root`, a few at a time. */
export async function drawPictures(root) {
  const waiting = [];
  for (const place of root.querySelectorAll("[data-latex]")) {
    const source = place.dataset.latex;
    if (shown.get(place) === source) continue;
    shown.set(place, source);
    const known = formulas.get(`true${source}`);
    place.replaceChildren(...(known ? [known.cloneNode(true)] : []));
    if (!known) waiting.push([place, source]);
  }
  if (waiting.length === 0) return;
  await breathe();
  await loadMathJax();
  let start = performance.now();
  for (const [place, source] of waiting) {
    if (performance.now() - start > MAX_BUSY) {
      await breathe();
      start = performance.now();
    }
    // It may be gone or have become something else in the meantime.
    const isWanted = () => place.isConnected && shown.get(place) === source;
    const picture = isWanted() && await pictureOf(source, true);
    if (picture && isWanted()) place.replaceChildren(picture);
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
