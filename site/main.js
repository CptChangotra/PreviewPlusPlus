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
    button.textContent = status.textContent = await copy(document.getElementById(button.dataset.copy));
    clearTimeout(reset);
    reset = setTimeout(() => { button.textContent = "copy"; status.textContent = ""; }, 1500);
  });
}

// Tour: the step nearest the reading line picks the screenshot, which then zooms in.
const steps = $$(".step"), shots = $$(".shot"), tour = $(".tour"), screen = $(".screen"), progress = $(".progress");
let current = -1, zoomTimer;
function show(index) {
  if (index === current) return;
  current = index;
  clearTimeout(zoomTimer);
  steps.forEach((step, i) => step.classList.toggle("on", i === index));
  shots.forEach((shot, i) => { shot.classList.toggle("on", i === index); shot.classList.remove("zoom"); });
  if (!still) zoomTimer = setTimeout(() => shots[index].classList.add("zoom"), 700);
}

// Hero window starts tipped back and flattens as you scroll; the pointer nudges it.
const tilt = $(".tilt");
function onScroll() {
  if (!still) {
    const p = Math.min(scrollY / 600, 1);
    tilt.style.setProperty("--rx", `${16 * (1 - p)}deg`);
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
current = -1;
onScroll();

if (!still) {
  $("#hero").addEventListener("pointermove", event => tilt.style.setProperty("--ry", `${(event.clientX / innerWidth - 0.5) * 7}deg`));
}
for (const tile of $$(".tile")) {
  tile.addEventListener("pointermove", event => {
    const box = tile.getBoundingClientRect();
    tile.style.setProperty("--x", `${event.clientX - box.left}px`);
    tile.style.setProperty("--y", `${event.clientY - box.top}px`);
  });
}

// Workspace colours, the same ones the app offers.
const dots = $$(".dot");
function setColour(dot) {
  root.style.setProperty("--rgb", dot.dataset.colour);
  dots.forEach(other => other.setAttribute("aria-pressed", other === dot));
}
dots.forEach(dot => dot.addEventListener("click", () => setColour(dot)));

// Type the ppp commands once the terminal is on screen.
const typed = $("#typed"), term = $(".term");
if (!still && "IntersectionObserver" in window) {
  const text = typed.textContent;
  // Hold the finished height so the page does not jump while typing.
  term.querySelector("pre").style.minHeight = `${term.querySelector("pre").offsetHeight}px`;
  typed.textContent = "";
  new IntersectionObserver((entries, observer) => {
    if (!entries[0].isIntersecting) return;
    observer.disconnect();
    term.classList.add("typing");
    let length = 0;
    const timer = setInterval(() => {
      typed.textContent = text.slice(0, ++length);
      if (length >= text.length) clearInterval(timer);
    }, 28);
  }, { threshold: 0.4 }).observe(term);
}

if (!still && "IntersectionObserver" in window) {
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      entry.target.classList.add("seen");
      observer.unobserve(entry.target);
    }
  });
  for (const element of $$("#demo h2, .yt-facade, .video, #sort h2, .trick > div, #tour-title, #who h2, .side, #cli h2, #more h2, .tile, .term, #ram h2, .bars, #compare h2, #install h2, details")) {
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
  ["merge, reorder and tag", go("sort")],
  ["memory use", go("ram")],
  ["compare with Preview and Obsidian", go("compare")],
  ["ppp command line", go("cli")],
  ["install", go("install")],
  ["questions", go("faq")],
  ["open GitHub", () => { location.href = "https://github.com/CptChangotra/PreviewPlusPlus"; }],
  ...dots.map(dot => [`colour: ${dot.getAttribute("aria-label").split(" ")[0].toLowerCase()}`, () => setColour(dot)]),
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
const getItFree = $("header nav a.button");
if (getItFree) {
  getItFree.addEventListener("click", event => {
    event.preventDefault();
    const maxScroll = Math.max(0, document.documentElement.scrollHeight - innerHeight);
    const targetId = scrollY < maxScroll / 2 ? "hero-install" : "install";
    document.getElementById(targetId)?.scrollIntoView({ behavior: "smooth", block: "center" });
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

// Clips play only while on screen, and stay paused once you pause them.
for (const figure of $$(".video")) {
  const video = figure.querySelector("video"), play = figure.querySelector(".play");
  video.muted = true;
  let paused = false, visible = false;
  const sync = () => {
    if (visible && !paused) {
      video.play().catch(() => { play.textContent = "play"; });
    } else {
      video.pause();
    }
    play.textContent = paused ? "play" : "pause";
  };
  play.hidden = false;
  play.addEventListener("click", () => { paused = !paused; visible = true; sync(); });
  if ("IntersectionObserver" in window) {
    new IntersectionObserver(entries => { visible = entries[0].isIntersecting; sync(); }, { threshold: 0.1 }).observe(video);
  } else {
    visible = true;
  }
  sync();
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
