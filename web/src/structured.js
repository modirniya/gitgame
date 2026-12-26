// The structured data (schema.org JSON-LD) the build adds to the pages under /git from the list in pages.js
// (vite.config.js), so it can't disagree with them: on each page a breadcrumb, the door then the page, and on the door
// the list of its pages. The other doors (/teach, /teams, /new-to-git) get a breadcrumb from the home page, the
// home page a WebSite node, and the about page its whole JSON-LD: an AboutPage published by NeuEra Apps LLC, with a
// breadcrumb from the home page. What each page is (a TechArticle, HowTo, ...) stays in the page's own JSON-LD.
import { domain, name } from "./brand.js";
import { pages } from "./pages.js";

const door = { name: "What Git said", url: `https://${domain}/git` };
const under = pages.filter((p) => p.path.startsWith("git/"));
const url = (path) => `https://${domain}/${path}`;
const doors = pages.filter((p) => !p.legal && !p.foot && !p.path.includes("/") && p.path !== "git");
const about = pages.find((p) => p.path === "about");
// The publisher, the same node on every NeuEra site.
export const publisher = {
  "@type": "Organization",
  "@id": "https://legal.neuera.app/#organization",
  name: "NeuEra Apps LLC",
  url: "https://legal.neuera.app/",
};

// "<" escaped, so nothing in a name can close the script element early
const script = (data) =>
  `<script type="application/ld+json">${JSON.stringify(data).replaceAll("<", "\\u003c")}</script>`;

// the JSON-LD for the page at /<path>, or "" for a page with none of its own here
export function structuredData(path) {
  if (path === about.path)
    return script({
      "@context": "https://schema.org",
      "@type": "AboutPage",
      name: `${about.title} ${name}`,
      url: url(about.path),
      publisher: { "@id": publisher["@id"] },
      breadcrumb: {
        "@type": "BreadcrumbList",
        itemListElement: [
          { "@type": "ListItem", position: 1, name, item: url("") },
          { "@type": "ListItem", position: 2, name: about.title, item: url(about.path) },
        ],
      },
    });
  if (path === "")
    return script({
      "@context": "https://schema.org",
      "@type": "WebSite",
      name,
      url: url(""),
      publisher,
    });
  const top = doors.find((p) => p.path === path);
  if (top)
    return script({
      "@context": "https://schema.org",
      "@type": "BreadcrumbList",
      itemListElement: [
        { "@type": "ListItem", position: 1, name, item: url("") },
        { "@type": "ListItem", position: 2, name: top.title, item: url(top.path) },
      ],
    });
  if (path === "git")
    return script({
      "@context": "https://schema.org",
      "@type": "CollectionPage",
      name: door.name,
      url: door.url,
      mainEntity: {
        "@type": "ItemList",
        itemListElement: under.map((p, i) => ({
          "@type": "ListItem",
          position: i + 1,
          url: url(p.path),
          name: p.title,
        })),
      },
    });
  const page = under.find((p) => p.path === path);
  if (!page) return "";
  return script({
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    itemListElement: [
      { "@type": "ListItem", position: 1, name: door.name, item: door.url },
      { "@type": "ListItem", position: 2, name: page.title, item: url(page.path) },
    ],
  });
}
