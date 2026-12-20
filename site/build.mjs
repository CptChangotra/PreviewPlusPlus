// Writes the RAM section of index.html from the benchmark file. Run after a new benchmark: node site/build.mjs
import { readFileSync, writeFileSync } from "node:fs";

const bench = JSON.parse(readFileSync(new URL("../promo/bench/bench.json", import.meta.url)));
const page = new URL("index.html", import.meta.url);
const ours = bench.previewpp_mb, theirs = bench.obsidian_mb;
if (!(ours < theirs * 0.9)) throw new Error("Preview++ is not clearly lower: remove the RAM section instead.");

const runs = bench.runs.length / 2;
const bar = (name, mb, cls) =>
  `<li class="${cls}"><span>${name}</span><b>${mb} MB</b><i style="--w:${(mb / Math.max(ours, theirs)).toFixed(3)}"></i></li>`;
const section = `<!-- ram:start -->
    <section id="ram" aria-labelledby="ram-title">
      <h2 id="ram-title">Same files open.<br><em>${Math.round((1 - ours / theirs) * 100)}% less RAM.</em></h2>
      <ul class="bars">${bar("Preview++", ours, "ours")}${bar("Obsidian", theirs, "theirs")}</ul>
      <p class="fine">${bench.chip}, ${bench.ram_gb} GB, macOS ${bench.macos}. Same ${bench.files} files, ${bench.idle_s} s idle, median of ${runs}, total memory footprint including helper processes. Default settings, no plugins. <a href="https://github.com/CptChangotra/PreviewPlusPlus/tree/main/promo/bench">Run it yourself</a>.</p>
    </section>
    <!-- ram:end -->`;

const html = readFileSync(page, "utf8");
const marked = /<!-- ram:start -->[\s\S]*<!-- ram:end -->/;
writeFileSync(page, marked.test(html)
  ? html.replace(marked, () => section)
  : html.replace('<section id="compare"', () => `${section}\n\n    <section id="compare"`));
