import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { name } from "./brand.js";
import { pages } from "./pages.js";
import dates from "./page-dates.json" with { type: "json" };

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

describe.each(pages)("the page at /$path", ({ path, title }) => {
  const html = read(`${path}/index.html`);

  it("has what a search result reads, its own address as canonical, and a way into the game", () => {
    expect(html).toContain(`<title>${title} · %BRAND%</title>`);
    const description = html.match(/name="description"\s+content="([^"]*)"/)[1];
    expect(description.length).toBeGreaterThan(70);
    expect(description.length).toBeLessThanOrEqual(160);
    expect(html).toContain(`<link rel="canonical" href="https://%DOMAIN%/${path}" />`);
    expect(html.match(/<h1[ >]/g)).toHaveLength(1);
    expect(html).toContain('href="/play"');
  });

  it("previews when its link is shared: its own title, address and the link-preview image", () => {
    for (const tag of ["og:title", "og:description", "og:image", "og:image:alt"])
      expect(html).toContain(`property="${tag}"`);
    expect(html).toContain(`<meta property="og:url" content="https://%DOMAIN%/${path}" />`);
    expect(html).toContain('<meta name="twitter:card" content="summary_large_image" />');
  });

  it("has the days it was first published and last changed, from its file's history (scripts/page-dates.sh)", () => {
    const { published, modified } = dates[path];
    expect(published).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(modified).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(published <= modified).toBe(true);
    if (/"@type": "(Tech)?Article"/.test(html)) {
      expect(html).toContain('"datePublished": "%PUBLISHED%"');
      expect(html).toContain('"dateModified": "%MODIFIED%"');
    }
  });

  // the build adds the source of this version, the privacy policy and the terms to it (vite.config.js)
  it("has a footer for the build to fill", () => {
    expect(html).toContain('<footer class="site-foot">');
  });

  it("quotes only what scripts/git-output.sh captured, and names the Git that printed it", () => {
    const quoted = [...html.matchAll(/%CAPTURE:([a-z0-9-]+)%/g)].map((m) => m[1]);
    for (const scenario of quoted) expect(read(`captures/${scenario}.txt`)).toMatch(/^# git version /);
    if (quoted.length) expect(html).toContain("Git %GIT_VERSION%");
  });
});

// a search result shows about 60 characters of a title; the words people search, Git's own, go first
it("a title under /git fills a search result's line without being cut", () => {
  for (const { path, title } of pages)
    if (path === "git" || path.startsWith("git/")) {
      expect(`${title} · ${name}`.length, path).toBeGreaterThanOrEqual(50);
      expect(`${title} · ${name}`.length, path).toBeLessThanOrEqual(60);
    }
});

it("the door at /git links every page under it", () => {
  const door = read("git/index.html");
  for (const { path } of pages) if (path.startsWith("git/")) expect(door).toContain(`href="/${path}"`);
});

it("the landing page links the /git pages that explain the lines its terminal prints", () => {
  const landing = read("index.html");
  expect(landing).toContain('<a href="/git/non-fast-forward">! [rejected]');
  expect(landing).toContain('<a href="/git/forced-update">+ 8e1da02...b0ba026');
});

it("every page under /git is linked from a page other than the door", () => {
  const others = ["index.html", ...pages.map((p) => `${p.path}/index.html`)].filter((f) => f !== "git/index.html");
  for (const { path } of pages)
    if (path.startsWith("git/")) {
      const from = others.filter((f) => f !== `${path}/index.html` && read(f).includes(`href="/${path}"`));
      expect(from, path).not.toHaveLength(0);
    }
});

it('no link on a page reads only "why": its words name where it goes', () => {
  for (const { path } of pages) expect(read(`${path}/index.html`), path).not.toMatch(/<a [^>]*>\s*why\s*<\/a>/);
});

it("the landing page has its days too, for the sitemap", () => {
  expect(dates[""].modified).toMatch(/^\d{4}-\d{2}-\d{2}$/);
});

it("the landing page's header links every door", () => {
  const landing = read("index.html");
  for (const { path, legal, foot } of pages)
    if (!path.includes("/") && !legal && !foot) expect(landing).toContain(`href="/${path}"`);
  expect(landing).toContain('<footer class="site-foot">');
});

it("the page for an address that is no page links back in, and is left out of search", () => {
  const missing = read("404.html");
  expect(missing).toContain('<meta name="robots" content="noindex" />');
  expect(missing).not.toContain('rel="canonical"');
  for (const href of ["/", "/git", "/play"]) expect(missing).toContain(`href="${href}"`);
  expect(missing).toContain('<footer class="site-foot">');
});

it("the game's page previews when a room link to it is pasted into a chat, and stays out of search", () => {
  const game = read("play/index.html");
  expect(game).toContain('<meta name="robots" content="noindex" />');
  for (const tag of ["og:title", "og:description", "og:url", "og:image", "og:image:alt"])
    expect(game).toContain(`property="${tag}"`);
  expect(game).toContain('<meta name="twitter:card" content="summary_large_image" />');
});
