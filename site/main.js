const root = document.documentElement;
const $ = selector => document.querySelector(selector);
const $$ = selector => [...document.querySelectorAll(selector)];
// Always animate, overriding the system reduced-motion setting.
const calm = false;
const still = false;
root.classList.add("motion");
const status = $("#status");
root.classList.add("js");

async function copy(source) {
  try {
    await navigator.clipboard.writeText(source.textContent);
    return "copied ✓";
  } catch {
    // No clipboard access: select the text so ⌘C works.
    getSelection().selectAllChildren(source);
    return "press ⌘C";
  }
}
for (const button of $$("[data-copy]")) {
  let reset;
  button.addEventListener("click", async () => {
    status.textContent = await copy(document.getElementById(button.dataset.copy));
    button.classList.toggle("done", status.textContent === "copied ✓");
    clearTimeout(reset);
    reset = setTimeout(() => { button.classList.remove("done"); status.textContent = ""; }, 1800);
  });
}

// IntersectionObserver sees every stacked tour panel, including the transparent ones.
const syncClips = new Map();
for (const figure of $$(".video")) {
  const video = figure.querySelector("video"), play = figure.querySelector(".play");
  const panel = figure.closest(".shot"), card = figure.closest(".card");
  let paused = false, visible = !("IntersectionObserver" in window);
  video.muted = true;
  const label = () => { play.textContent = video.paused ? "play" : "pause"; };
  const sync = () => {
    if (visible && !paused && !panel?.inert && (!card || card.classList.contains("front"))) {
      video.play().catch(label);
    } else {
      video.pause();
    }
    label();
  };
  if (panel || card) syncClips.set(panel || card, sync);
  play.hidden = false;
  play.addEventListener("click", () => {
    paused = !video.paused;
    // Play on a card further right brings it to the left, where videos run.
    if (!paused && card && !card.classList.contains("front")) card.scrollIntoView({ behavior: "smooth", inline: "start", block: "nearest" });
    sync();
  });
  if ("IntersectionObserver" in window) {
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      sync();
    }).observe(video);
  } else {
    queueMicrotask(sync);
  }
}

function setPanelActive(panel, active) {
  if (panel.inert === !active) return;
  panel.inert = !active;
  syncClips.get(panel)?.();
}

// The step nearest the reading line picks the visible panel.
const steps = $$(".step"), shots = $$(".shot"), tour = $(".tour"), screen = $(".screen"), progress = $(".progress");
let current = -1;
function show(index) {
  if (index === current) return;
  current = index;
  steps.forEach((step, i) => step.classList.toggle("on", i === index));
  shots.forEach((shot, i) => {
    shot.classList.toggle("on", i === index);
    setPanelActive(shot, i === index);
  });
}

// The hero window faces the pointer; it also grows a touch as you scroll.
const tilt = $(".tilt");
function onScroll() {
  if (!still) {
    const p = Math.min(scrollY / 600, 1);
    tilt.style.setProperty("--s", 0.94 + 0.06 * p);
  }
  const narrow = innerWidth <= 860;
  const line = narrow ? screen.getBoundingClientRect().bottom + 100 : innerHeight / 2;
  let nearest = 0, best = Infinity;
  steps.forEach((step, i) => {
    const box = step.getBoundingClientRect();
    const distance = Math.abs(box.top + box.height / 2 - line);
    if (distance < best) { best = distance; nearest = i; }
  });
  const box = tour.getBoundingClientRect();
  if (box.top < innerHeight && box.bottom > 0) show(nearest);
  progress.style.setProperty("--p", Math.min(Math.max((line - box.top) / box.height, 0), 1));
}
let queued = false;
const schedule = () => {
  if (queued) return;
  queued = true;
  requestAnimationFrame(() => { queued = false; onScroll(); });
};
addEventListener("scroll", schedule, { passive: true });
addEventListener("resize", schedule);
show(0);
onScroll();

if (!still) {
  // The angle from the window's centre to the pointer, as if the pointer floated 1400px in front of the page.
  const angle = offset => Math.atan(offset / 1400) * 180 / Math.PI * 0.4; // damped: a few degrees near, about 13 at the far edge
  const face = (x, y) => { tilt.style.setProperty("--ry", `${x}deg`); tilt.style.setProperty("--rx", `${y}deg`); };
  addEventListener("pointermove", event => {
    // Measured on the parent, which does not turn, so the tilt cannot feed back into itself.
    const box = tilt.parentElement.getBoundingClientRect();
    face(angle(event.clientX - box.left - box.width / 2), -angle(event.clientY - box.top - box.height / 2));
  }, { passive: true });
  root.addEventListener("pointerleave", () => face(0, 0));
}

// Sideways galleries: the arrows move one card and grey out at either end.
for (const gallery of $$(".gallery")) {
  const track = gallery.querySelector(".track"), arrows = gallery.querySelector(".arrows");
  const [back, next] = arrows.querySelectorAll("button");
  const cards = [...track.querySelectorAll(".card")];
  const update = () => {
    // Only the leftmost card plays.
    const edge = track.getBoundingClientRect().left + parseFloat(getComputedStyle(track).paddingLeft);
    const gap = card => Math.abs(card.getBoundingClientRect().left - edge);
    const front = cards.reduce((best, card) => gap(card) < gap(best) ? card : best);
    for (const card of cards) {
      if (card.classList.contains("front") === (card === front)) continue;
      card.classList.toggle("front", card === front);
      syncClips.get(card)?.();
    }
    back.disabled = track.scrollLeft < 4;
    next.disabled = track.scrollLeft > track.scrollWidth - track.clientWidth - 4;
  };
  for (const button of [back, next]) {
    button.addEventListener("click", () => {
      const card = track.querySelector(".card");
      track.scrollBy({ left: button.dataset.dir * (card.offsetWidth + parseFloat(getComputedStyle(track).columnGap)), behavior: "smooth" });
    });
  }
  track.addEventListener("scroll", update, { passive: true });
  addEventListener("resize", update);
  arrows.hidden = false;
  update();
}

if (!still && "IntersectionObserver" in window) {
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      entry.target.classList.add("seen");
      observer.unobserve(entry.target);
    }
  });
  for (const element of $$("#demo h2, .yt-facade, #cli .video, #closer h2, #sort h2, .gallery, #tour-title, #who h2, .side, #cli h2, #ram h2, .bars, #compare h2, #install h2, details")) {
    // Only hide what is still below the screen, so nothing visible flashes.
    if (element.getBoundingClientRect().top < innerHeight) continue;
    element.classList.add("rise");
    observer.observe(element);
  }
}

// ⌘K: jump around the page, the way the app lists its shortcuts.
const palette = $("#palette"), input = palette.querySelector("input"), list = palette.querySelector("ul");
const go = id => () => document.getElementById(id).scrollIntoView();
const actions = [
  ["copy the install command", async () => { status.textContent = await copy($("#hero-brew")); }],
  ["watch the demo", go("demo")],
  ["take the tour", go("tour")],
  ["read, mark and connect", go("closer")],
  ["sort and switch", go("sort")],
  ["everything else", go("features")],
  ["memory use", go("ram")],
  ["compare with Preview and Obsidian", go("compare")],
  ["ppp command line", go("cli")],
  ["install", go("install")],
  ["questions", go("faq")],
  ["open GitHub", () => { location.href = "https://github.com/CptChangotra/PreviewPlusPlus"; }],
];
for (const button of $$("[data-yt]")) {
  button.addEventListener("click", () => {
    const iframe = document.createElement("iframe");
    iframe.src = `https://www.youtube.com/embed/${button.dataset.yt}?autoplay=1&rel=0`;
    iframe.title = "Preview++ demo video";
    iframe.allow = "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share";
    iframe.referrerPolicy = "strict-origin-when-cross-origin";
    iframe.allowFullscreen = true;
    button.replaceWith(iframe);
  });
}
// Once the page scrolls, the header folds to its icon in the corner. It opens in place when the pointer comes near,
// or on keyboard focus or a tap.
const header = $("header"), nav = header.querySelector("nav");
let openWidth = 0, hovered = false, tapped = false;
const fold = () => {
  const past = scrollY > 40; // a small nudge is enough; no need to leave the hero first
  header.classList.toggle("folded", past && !hovered && !tapped && !header.querySelector(":focus-visible"));
  header.style.setProperty("--shift", past ? "0px" : `${(openWidth - header.clientWidth) / 2}px`);
};
const measure = () => {
  header.classList.remove("dock", "ready", "folded");
  openWidth = nav.offsetWidth;
  header.style.setProperty("--open", `${openWidth}px`);
  header.classList.add("dock");
  fold();
  nav.offsetWidth; // settle the first position before transitions switch on
  header.classList.add("ready");
};
addEventListener("pointermove", event => {
  if (event.pointerType !== "mouse") return;
  // Generous reach: 90px around the pill, or around the whole header once it is open.
  const reach = 90, box = header.getBoundingClientRect();
  const width = header.classList.contains("folded") ? 49 : openWidth;
  const near = header.classList.contains("dock") && event.clientY < box.bottom + reach && event.clientX > box.right - width - reach;
  if (near !== hovered) { hovered = near; fold(); }
}, { passive: true });
document.documentElement.addEventListener("pointerleave", () => { hovered = false; fold(); });
header.addEventListener("focusin", fold);
header.addEventListener("focusout", () => setTimeout(fold));
header.addEventListener("click", event => {
  if (!header.classList.contains("folded")) return;
  event.preventDefault();
  event.stopPropagation();
  tapped = true;
  fold();
}, true);
addEventListener("pointerdown", event => { if (!header.contains(event.target)) { tapped = false; fold(); } });
addEventListener("scroll", () => { tapped = false; fold(); }, { passive: true });
addEventListener("resize", measure);
// Dock only once the header's fonts are in, so the width is measured once. This also waits for the rest
// of this script, which shows the ⌘K button. Until then the header is centred by the normal page flow.
const dock = () => Promise.all([400, 700, 800].map(weight => document.fonts.load(`${weight} 13px "JetBrains Mono"`))).then(measure, measure);
// Waiting for "load" as well makes sure the stylesheet is applied: measured unstyled, the header spans the window.
if (document.readyState === "complete") dock();
else addEventListener("load", dock);

// The header's install button goes to the nearer terminal, which glows gold once it is in view.
const installButton = $("header nav a.button");
if (installButton) {
  let observer, timer;
  const glow = box => {
    clearTimeout(timer);
    box.classList.add("arrived");
    timer = setTimeout(() => box.classList.remove("arrived"), 1200);
  };
  installButton.addEventListener("click", event => {
    event.preventDefault();
    const maxScroll = Math.max(0, document.documentElement.scrollHeight - innerHeight);
    const target = document.getElementById(scrollY < maxScroll / 2 ? "hero-install" : "install");
    const box = target.matches(".code") ? target : target.querySelector(".code");
    observer?.disconnect();
    clearTimeout(timer);
    for (const lit of $$(".code.arrived")) lit.classList.remove("arrived");
    if ("IntersectionObserver" in window) {
      observer = new IntersectionObserver(([entry]) => {
        if (entry.intersectionRatio < 0.9) return;
        observer.disconnect();
        glow(box);
      }, { threshold: 0.9 });
      observer.observe(box);
    } else glow(box);
    target.scrollIntoView({ behavior: "smooth", block: "center" });
  });
}
let matches = [], selected = 0;
function run(index) {
  const action = matches[index];
  if (!action) return;
  palette.close();
  action[1]();
}
function render() {
  matches = actions.filter(([name]) => name.toLowerCase().includes(input.value.trim().toLowerCase()));
  selected = Math.min(Math.max(selected, 0), Math.max(matches.length - 1, 0));
  list.replaceChildren(...matches.map(([name], i) => {
    const item = document.createElement("li"), button = document.createElement("button");
    button.type = "button";
    button.textContent = name;
    button.classList.toggle("on", i === selected);
    button.addEventListener("click", () => run(i));
    item.append(button);
    return item;
  }));
}
function openPalette() {
  input.value = "";
  selected = 0;
  render();
  palette.showModal();
}
const opener = $(".palette-open");
opener.hidden = false;
opener.addEventListener("click", openPalette);
input.addEventListener("input", () => { selected = 0; render(); });
input.addEventListener("keydown", event => {
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    selected += event.key === "ArrowDown" ? 1 : -1;
    render();
    list.querySelector(".on")?.scrollIntoView({ block: "nearest" });
  } else if (event.key === "Enter") {
    event.preventDefault();
    run(selected);
  }
});
palette.addEventListener("click", event => { if (event.target === palette) palette.close(); });
addEventListener("keydown", event => {
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
    event.preventDefault();
    palette.open ? palette.close() : openPalette();
  }
});

// Vim motions, like the app's: j/k step through the showcases, d/u or Ctrl+D/U half a page, gg/G top and bottom,
// J/K next and previous section, / or : opens the jump palette.
const sections = $$("main > section");
let pendingG = 0, stepTarget = 0, stepAt = -Infinity;
// Every resting place on the page: each section, each tour step, and the merged state of the six-apps scroll.
function stops() {
  const y = element => element.getBoundingClientRect().top + scrollY;
  const centred = element => y(element) + element.offsetHeight / 2 - innerHeight / 2;
  const list = [];
  for (const section of sections) {
    if (section.id === "tour") {
      list.push(y(section), ...steps.map(centred));
    } else if (section.id === "merge") {
      list.push(y(section), y(section) + 0.75 * (section.offsetHeight - innerHeight));
    } else {
      list.push(y(section));
    }
  }
  list.push(root.scrollHeight - innerHeight);
  return list.map(Math.round).sort((a, b) => a - b);
}
// One showcase per press. A press mid-scroll continues from where the last one is heading.
function step(direction) {
  const from = performance.now() - stepAt < 700 ? stepTarget : scrollY;
  const all = stops();
  const next = direction > 0 ? all.find(top => top > from + 4) : all.findLast(top => top < from - 4);
  if (next === undefined) return;
  stepTarget = next;
  stepAt = performance.now();
  scrollTo({ top: next, behavior: "smooth" });
}
addEventListener("keydown", event => {
  const target = event.target;
  const pageKey = event.ctrlKey && (event.key === "d" || event.key === "u");
  if (event.metaKey || event.altKey || (event.ctrlKey && !pageKey) || palette.open
      || target.closest("input, textarea, select, [contenteditable]")) return;
  const page = innerHeight / 2;
  const scroll = top => scrollBy({ top, behavior: "auto" });
  const hop = direction => {
    const tops = sections.map(section => section.getBoundingClientRect().top);
    const index = direction > 0 ? tops.findIndex(top => top > 8) : tops.findLastIndex(top => top < -8);
    sections[index]?.scrollIntoView();
  };
  const isSecondG = event.key === "g" && performance.now() - pendingG < 600;
  pendingG = event.key === "g" && !isSecondG ? performance.now() : 0;
  switch (event.key) {
    case "j": step(1); break;
    case "k": step(-1); break;
    case "d": scroll(page); break;
    case "u": scroll(-page); break;
    case "g": if (isSecondG) scrollTo({ top: 0, behavior: "auto" }); else return; break;
    case "G": scrollTo({ top: root.scrollHeight, behavior: "auto" }); break;
    case "J": hop(1); break;
    case "K": hop(-1); break;
    case "/": case ":": openPalette(); break;
    default: return;
  }
  event.preventDefault();
});

// Reading progress, and six loose windows collapsing into one as you scroll.
const merge = $("#merge"), scrollbar = $(".scrollbar");
const clamp = value => Math.min(Math.max(value, 0), 1);
const ease = value => value * value * (3 - 2 * value);
if (!still) merge.classList.add("live");
let merging = false;
function onMerge() {
  merging = false;
  scrollbar.style.setProperty("--read", clamp(scrollY / (root.scrollHeight - innerHeight)));
  if (still) return;
  const box = merge.getBoundingClientRect();
  const p = clamp(-box.top / (box.height - innerHeight));
  merge.style.setProperty("--m", ease(clamp((p - 0.1) / 0.5)));
  merge.style.setProperty("--in", ease(clamp((p - 0.45) / 0.25)));
}
const scheduleMerge = () => {
  if (merging) return;
  merging = true;
  requestAnimationFrame(onMerge);
};
addEventListener("scroll", scheduleMerge, { passive: true });
addEventListener("resize", scheduleMerge);
onMerge();

// The closing terminal types its two commands once it is in view.
const terminal = $("#install .code");
if (!still && "IntersectionObserver" in window && terminal.getBoundingClientRect().top > innerHeight) {
  terminal.classList.add("wait");
  new IntersectionObserver((entries, observer) => {
    if (!entries[0].isIntersecting) return;
    terminal.classList.replace("wait", "run");
    observer.disconnect();
  }, { threshold: 0.6 }).observe(terminal);
}

// Comparison rows slide in one after another.
const table = $("table");
if (!still && "IntersectionObserver" in window && table.getBoundingClientRect().top > innerHeight) {
  table.classList.add("wait");
  new IntersectionObserver((entries, observer) => {
    if (!entries[0].isIntersecting) return;
    table.classList.remove("wait");
    observer.disconnect();
  }, { threshold: 0.2 }).observe(table);
}

// A way to stop it, offered to anyone whose system asks for reduced motion.
if (calm) {
  const toggle = document.createElement("button");
  toggle.type = "button";
  toggle.className = "motion-toggle";
  toggle.textContent = still ? "▶ play animations" : "❚❚ stop animations";
  toggle.addEventListener("click", () => {
    try { localStorage.setItem("motion", still ? "on" : "off"); } catch {}
    location.reload();
  });
  document.body.append(toggle);
}

if (!still && "IntersectionObserver" in window) {
  // Memory figures count up as the bars grow.
  const figures = $$(".bars b");
  if (figures.length) {
    const targets = figures.map(figure => parseFloat(figure.textContent));
    new IntersectionObserver((entries, observer) => {
      if (!entries[0].isIntersecting) return;
      observer.disconnect();
      const start = performance.now();
      const count = now => {
        const t = Math.min((now - start) / 1400, 1);
        figures.forEach((figure, i) => { figure.textContent = `${(targets[i] * (1 - (1 - t) ** 3)).toFixed(1)} MB`; });
        if (t < 1) requestAnimationFrame(count);
      };
      requestAnimationFrame(count);
    }, { threshold: 0.6 }).observe($(".bars"));
  }

  // The two audience cards lean toward the pointer.
  for (const card of $$(".side")) {
    card.addEventListener("pointermove", event => {
      const box = card.getBoundingClientRect();
      card.style.setProperty("--ty", `${((event.clientX - box.left) / box.width - 0.5) * 7}deg`);
      card.style.setProperty("--tx", `${(0.5 - (event.clientY - box.top) / box.height) * 7}deg`);
    });
    card.addEventListener("pointerleave", () => {
      card.style.removeProperty("--tx");
      card.style.removeProperty("--ty");
    });
  }
}
