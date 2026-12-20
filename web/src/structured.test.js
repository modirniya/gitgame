import { describe, expect, it } from "vitest";
import { pages } from "./pages.js";
import { structuredData } from "./structured.js";

const parse = (html) => JSON.parse(html.match(/^<script type="application\/ld\+json">(.*)<\/script>$/s)[1]);
const under = pages.filter((p) => p.path.startsWith("git/"));

describe("the structured data the build adds", () => {
  it("lists every page under /git on the door, in the order of pages.js", () => {
    const door = parse(structuredData("git"));
    expect(door["@type"]).toBe("CollectionPage");
    expect(door.url).toBe("https://gitgame.online/git");
    expect(door.mainEntity.itemListElement.map((i) => i.url)).toEqual(
      under.map((p) => `https://gitgame.online/${p.path}`),
    );
    expect(door.mainEntity.itemListElement.map((i) => i.position)).toEqual(under.map((_, i) => i + 1));
  });

  it("gives each page under /git a breadcrumb: the door, then the page", () => {
    for (const { path, title } of under) {
      const crumbs = parse(structuredData(path));
      expect(crumbs["@type"]).toBe("BreadcrumbList");
      expect(crumbs.itemListElement).toEqual([
        { "@type": "ListItem", position: 1, name: "What Git said", item: "https://gitgame.online/git" },
        { "@type": "ListItem", position: 2, name: title, item: `https://gitgame.online/${path}` },
      ]);
    }
  });

  it("makes /about an AboutPage published by NeuEra Apps LLC, with a breadcrumb: the home page, then the page", () => {
    const page = parse(structuredData("about"));
    expect(page["@type"]).toBe("AboutPage");
    expect(page.url).toBe("https://gitgame.online/about");
    expect(page.publisher).toEqual({ "@id": "https://legal.neuera.app/#organization" });
    expect(page.breadcrumb["@type"]).toBe("BreadcrumbList");
    expect(page.breadcrumb.itemListElement).toEqual([
      { "@type": "ListItem", position: 1, name: "Git Game", item: "https://gitgame.online/" },
      { "@type": "ListItem", position: 2, name: "About", item: "https://gitgame.online/about" },
    ]);
  });

  it("gives /teach, /teams and /new-to-git a breadcrumb: the home page, then the page", () => {
    for (const path of ["teach", "teams", "new-to-git"]) {
      const { title } = pages.find((p) => p.path === path);
      const crumbs = parse(structuredData(path));
      expect(crumbs["@type"]).toBe("BreadcrumbList");
      expect(crumbs.itemListElement).toEqual([
        { "@type": "ListItem", position: 1, name: "Git Game", item: "https://gitgame.online/" },
        { "@type": "ListItem", position: 2, name: title, item: `https://gitgame.online/${path}` },
      ]);
    }
  });

  it("gives the home page a WebSite node with the NeuEra publisher", () => {
    const site = parse(structuredData(""));
    expect(site["@type"]).toBe("WebSite");
    expect(site.url).toBe("https://gitgame.online/");
    expect(site.publisher["@id"]).toBe("https://legal.neuera.app/#organization");
  });

  it("adds nothing to the other pages", () => {
    for (const path of ["play", "privacy", "terms", "404.html", "git/no-such-page"])
      expect(structuredData(path)).toBe("");
  });
});
