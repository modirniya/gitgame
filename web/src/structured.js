// The structured data (schema.org JSON-LD) the build adds to the pages under /git from the list in pages.js
// (vite.config.js), so it can't disagree with them: on each page a breadcrumb, the door then the page, and on the door
// the list of its pages. What each page is (a TechArticle) stays in the page's own JSON-LD.
import { domain } from "./brand.js";
import { pages } from "./pages.js";

const door = { name: "What Git said", url: `https://${domain}/git` };
const under = pages.filter((p) => p.path.startsWith("git/"));
const url = (path) => `https://${domain}/${path}`;

// "<" escaped, so nothing in a name can close the script element early
const script = (data) =>
  `<script type="application/ld+json">${JSON.stringify(data).replaceAll("<", "\\u003c")}</script>`;

// the JSON-LD for the page at /<path>, or "" for a page with none of its own here
export function structuredData(path) {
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
