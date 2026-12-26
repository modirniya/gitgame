// The pages beside the landing page and the game (docs/design/website-content.md): the doors at /git, /teach and
// /teams and, under /git, one page per line Git prints in the game and one per predicament it puts you in; and the
// privacy policy and the terms, which every footer links (`legal`) rather than the landing page's header, and the about
// page, which every footer links too (`foot`). One list,
// so the build's inputs, the sitemap, the door and the landing page's header agree; the test beside this file holds
// them to it. A page lives at web/<path>/index.html and is served at /<path>.
export const pages = [
  { path: "git", title: "What Git said: the game's Git output, explained" },
  { path: "git/non-fast-forward", title: "git push rejected: non-fast-forward, explained" },
  { path: "git/forced-update", title: "git push --force: forced update, explained" },
  { path: "git/conflict", title: "CONFLICT (content): a merge conflict, explained" },
  { path: "git/already-up-to-date", title: "Already up to date. and Everything up-to-date" },
  { path: "git/fast-forward", title: "Fast-forward, rebased, merged: how a pull lands" },
  { path: "git/force-pushed-over-me", title: "Someone force-pushed over my commit: get it back" },
  { path: "git/push-rejected", title: "git push rejected: the two commands that fix it" },
  { path: "git/lost-commit", title: "I lost a commit: getting it back with git reflog" },
  { path: "git/who-broke-main", title: "Who broke main: git blame, log -S and bisect" },
  { path: "git/undo-on-main", title: "git revert: undo a commit that's on main" },
  { path: "teach", title: "Teach Git with a game" },
  { path: "teams", title: "A 15-minute game of Git for your team" },
  { path: "new-to-git", title: "New to Git? Start here" },
  { path: "about", title: "About", foot: true },
  { path: "privacy", title: "Privacy policy", legal: true },
  { path: "terms", title: "Terms of use", legal: true },
];
