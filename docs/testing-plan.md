# Testing plan: what a machine checks, and what it could

*Status: Draft · Last verified: 2026-12-28 · Depends on [workflow.md](workflow.md) and [round-resolution.md](design/round-resolution.md)*

If a machine can check something, a person shouldn't have to. This page lists what the game promises, what tests hold it to those promises today, and what to build next. "Can be tested" means nobody has written it yet: pick one and open a pull request.

## 1. The game's promises

1. The same seed and the same packs always give the same game.
2. Every pack the remote accepts counts exactly once, or is replaced by the same player's later one.
3. A day closes once: at its deadline, or sooner when every pack is in.
4. A game survives anything that happens to the server. Coming back a second or a week later is the same thing.
5. A game that has started can be finished and replayed under the rules it started with, whatever is released since.
6. No player ever sees another's hidden cards, or whether a face-down commit is a bug.
7. Only the player who holds a seat writes for it.
8. Every game ends by its final day, and the score follows the rules.
9. What the client says an op will cost and do is what the remote does, unless another pack gets there first.
10. When the game quotes Git, those are Git's words.
11. Anyone can play at once, on a phone or a laptop, with no account.
12. A reminder comes at most once, and only to a player who asked for it.
13. The game keeps only what the [privacy page](../web/privacy/index.html) says, and loads nothing from other sites.

## 2. Part by part

Measured just after v0.7.3: 265 server tests cover 95% of the server's lines, and 256 client tests cover 83% of the client's. Coverage says a line ran, not that a test would notice if it were wrong. That is why section 7 breaks the code on purpose.

| Part | Tested today | Can be tested | Can't, and why |
|---|---|---|---|
| **Rules and resolver** | Each op. Thousands of random games: valid states, exact replay | More rules that must always hold; long games full of command cards, which random packs rarely reach | Whether the rules are fun: that needs players |
| **Game log and deadlines** | Folding, stale packs, early closing. Two writes at the same instant, on real connections. By hand, not in CI: the server killed over and over while many games play | Both of those as a nightly run, with several seeds; the clock moved | |
| **API and views** | The answers and refusals of each controller; hidden cards in 300 random games; limits and budgets | Malformed, huge and non-English input, generated from the route list; views read during a write | |
| **Live updates** | Signals after each write; the client's retries, with a stand-in stream | A real browser through a real restart, a slow network and a sleeping tab | |
| **Client** | Screens and pack editor in a simulated page (jsdom); one whole game through the client's modules, with no browser | Whole games by tapping, in Chromium, Firefox and WebKit, at phone and desktop size; keyboard only; screen-reader names; contrast; large text | Real iOS Safari: Playwright's WebKit is close, not the same |
| **Offline and install** | Nothing | The service worker: offline, a new version, an old tab after a release (Chromium only: Playwright sees service workers nowhere else) | Installing on a real home screen |
| **Reminders, email, GitHub sign-in** | Contents, signatures and links, against stand-ins that answer correctly | Stand-ins that are slow, wrong, down, or answer twice; a real local mail server | Delivery by a real push service or inbox: they belong to others |
| **Database** | Migrations on an empty Postgres 18, the version [ADR-0008](adr/0008-the-beta-shares-a-postgres.md) says the hosted game runs | Upgrading a database full of the last release's games; dump and restore | The hosted database itself: tests never touch it |
| **Release image** | Built, started, and a game played on it | The hosted machine's size (512 MB, one CPU) with hundreds of open tabs; stopping it mid-game | The host's own network and proxy |
| **Pages and Git's words** | Links, titles, dates; each quoted line comes from a capture | Running the captures again on the pinned Git; the game's own messages against real Git; broken links in the built site | How a search engine ranks a page |

## 3. The ten worst cases, in build order

Each runs against a real server and a real Postgres unless it says otherwise. Sizes are guesses at the lines of test code.

1. **Everyone at once, then the server dies.** *Built: [how to run it](../server/README.md#killing-the-server).* Many games play at once, and in each up to five people send two packs at the same instant. The server is killed and started again, over and over. Every accepted pack is in the log once, every day closed once, and every game reaches its release. Next: run it nightly. A fault that needs a kill at just the right moment can escape one seed, so each run takes several.
2. **A restart in mid-game, seen from the browser.** Two browsers in one game; the server restarts while one is writing a pack and the other watches a day play back. Neither reloads, and both end on the same table. (250)
3. **The deadline meets the last pack.** *Begun: two writes in a set order are in `mix test`.* The last pack, a replacement of it and the deadline's job land in the same instant, thousands of times. The day closes once, and each sender is told the truth. (150)
4. **An old game meets a new release.** Finished and half-played games saved from each release, folded by today's code and played on. An old tab sends a pack to the new server. (200, and a few saved games)
5. **The client's promise against the remote's answer.** Random tables, and every pack the editor would allow. The client's price must equal what the remote charges when that pack resolves first, and never be less than it charges in any other order without saying so. No server needed. (150)
6. **A lost answer.** The network drops after the remote stored the pack but before the phone heard. The player taps send again, goes offline, and comes back after the day has closed. One pack counts, and the screen says which. (200)
7. **The database goes away.** Slow, then refusing writes, then gone, then back, while days fall due. Nothing is half-written, players see an error they can act on, and overdue days close once. (200)
8. **The clock lies.** The server's clock jumps back an hour, then forward a week, around a deadline and a daylight-saving change. The phone's clock is wrong by a day. No day closes twice or never, and the screen never disagrees with the remote about which day is open. (150)
9. **A table of strangers.** Five seats in five languages: right-to-left text, emoji, zero-width characters, the longest handle and commit message, markup in both. One player leaves, one replaces a pack fifty times, one reads another's seat. Nothing breaks the layout, runs, or leaks. In all three browsers at phone size. (250)
10. **Outside services at their worst.** During a 24-hour day the push service answers slowly, then with an error, then twice; the mail server hangs; the server restarts between sending and recording. The game never waits for them, and nobody gets the same reminder twice. (200)

## 4. When each test runs

All of it fits on GitHub's standard runners, which are [free for public repositories](https://docs.github.com/en/billing/concepts/product-billing/github-actions), within the [limits](https://docs.github.com/en/actions/reference/limits) of 6 hours a job and 20 jobs at once. Larger runners cost money even here, so no test may need one.

| Set | When | What |
|---|---|---|
| **Fast** (10 minutes at most; about 2 today) | Each push to a pull request, and `main` | Today's five jobs; cases 3, 4 and 5 in short form with the cast; one tapped game in each browser at phone size |
| **Full** (split into jobs side by side) | Once on the finished change, before it merges; and on the exact commit to be tagged | All ten cases with every data set; every browser at both sizes; code broken on purpose; the last release's image upgraded with games under way; dump and restore; load at the hosted machine's size |
| **Long** (hours, split where a job would pass 6) | Nightly, if `main` changed that day | Case 1 with several new seeds; a million random games and a crowd played for a simulated month, also from new seeds; the captures on the pinned Git |
| **After a deploy** (5 minutes, reading only) | Each deploy | `/api/health` names the new version; every page in the sitemap loads with its security policy and without a script error. No player, game or pack is created |

GitHub [switches off scheduled workflows](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows) in a public repository after 60 days without activity. The other sets don't depend on the schedule.

**Each change arrives ready to merge.** The same steps every time:

1. Name the promise in section 1 that the change touches. If there is none, add one.
2. Change the tests and the data in the same pull request as the code. A check fails when the data generator doesn't know an op, card, event or route that the rules or the router has.
3. See the new test fail without the change, and pass with it.
4. The fast set runs on every push. When the change is finished, run the full set once.
5. Put the evidence in the pull request: the runs, their seeds, and the summary of what differs in the data.
6. Update this page if what is tested has changed.

## 5. The test data

Random packs find broken rules, but they don't look like people playing. **All of this data is invented,** by a generator in the repository. No real player's game, handle, message or address goes in, not even anonymised. Nothing in it can reach a person: email addresses are at `example.com`, IP addresses come from the ranges kept for documentation, push addresses point at the local stand-in, and handles use numbers the game never deals.

| Data set | What it holds | Used by |
|---|---|---|
| **The cast** | Ten players with a history, below, and the games they play together | Fast and full |
| **The crowd** | Thousands of generated players with habits mixed from the cast's: 2 to 5 seats, with and without bots, several people at one device, all three day lengths, every way a game can end | Full and long |
| **The hostile set** | Malformed and huge packs, markup and control characters in names and messages, forged seats and sessions, the same request many times | Full; a few in fast |
| **Older versions** | Finished and half-played games as each release stored them | Case 4, in every set |

**The cast.** Their habits explain their games:

1. **Mina** pulls before every push and always sends at breakfast.
2. **Tomás** force-pushes whenever he can, usually just before the deadline.
3. **Aiko** arms a reflog on the first day she can, and waits. Her messages are in Japanese.
4. **Lukas** hoards cards until the hand limit takes them. German, with very long words.
5. **Farah** writes in Persian, blames the biggest commit, and is often right.
6. **Sam** is new to Git: one op a day, many rejected pushes, a hint before each pack.
7. **Priya** rewrites each pack five times, on a train, on a poor connection.
8. **Joe** plays three seats at one laptop with his family, with names one letter long.
9. **Ines** plays keyboard only, with large text and a screen reader.
10. **Noor** plays eagerly for two days, forgets, and leaves the company. A week later she opens the game again.

**What makes it realistic.** Messages run from "fix typo" to a full Conventional Commit, plus the empty one and the longest allowed. People answer in a minute, at lunch or late in their own evening, bunch up before a deadline, and go quiet at weekends. Days cross midnight, a daylight-saving change and the new year. The game is in English; its players' words need not be.

**Can it be told from real play?** A reviewer that didn't make the data, a second AI or a person, reads a sample and tries to say what gives it away: everyone too prompt, messages too tidy, no one ever bored. What it finds goes into the habits, and the review is repeated until the finds are small.

**The same version and seed always give the same data.** When the rules change, one command makes it again, and the pull request shows what differs: how games end, how long they last, how often each card is played. Someone reads that before accepting it. Games from older versions are never made again, because they prove that old games still open.

## 6. Code changes that would help, in order

Proposals, each its own pull request. None changes how the game plays. Test switches are compiled out of the release image, and a test on that image proves it.

1. **Promises as checks.** A read-only command in the test tools folds a game and checks what must always hold: the log numbered without gaps, each day closed once, each card in one place. The server-kill test already reads the log this way; start from its checks, so that every test shares them.
2. **One clock.** The server asks the time directly in several modules. One small module that a test can set makes case 8 possible.
3. **Chance that can be repeated.** A game's own chance already comes from its seed. The seed itself, handles, room codes and the client's waiting times don't; let a test choose them. Session tokens stay truly random.
4. **A network and outside services that can fail.** Push, GitHub and mail have stand-ins that answer well. Make their addresses settings in a test build, so a local server can be slow, wrong or silent; and let tests pause or stop the server at named points, such as "stored, not yet answered".
5. **Steady names for controls.** Browser tests find a button by the name a screen reader says, so an unclear name fails. Add a test-only mark only where no such name can exist.
6. **One id that follows a step.** Each request already has an id in the server's log. In test builds, carry it from the tap to the stored pack, the closed day and the reminder, so a failure can be read from end to end.

**These would add to production, so they need the maintainer's yes first.** The privacy page is checked before either, and changed first if it would become untrue.

- **A better health check.** `/api/health` proves the database can be read. It could also say whether it accepts writes, and whether any day is overdue to close.
- **Hourly totals in the server's log:** overdue days, refused packs by reason, failed jobs, the time to fold a game. No player, handle, address or game id, no outside service, and nothing in the browser.

## 7. Rules for these tests

- **Random runs print their seed,** and take one, so a failure can be played again. Say what a seed does not fix, such as the order in which requests arrive.
- **Every real bug becomes a test** that fails before the fix and passes after it.
- **A new test is seen to fail once.** Break the code it guards, watch it fail, put the code back, and say so in the pull request. The full set does the same with small random changes to the rules, and lists those no test noticed.
- **Tests never touch the hosted game,** except to read public pages after a deploy. Outside services are always stand-ins.
- **A flaky test is a bug.** Fix it or delete it; never retry it until it passes.

## 8. What is left for a person

- **Is it fun, and are the rules clear?** Only players can say ([ADR-0002](adr/0002-beta-before-human-playtest.md)).
- **One game on a real iPhone when the phone layout or reminders change.** Installing, notifications and Safari's own bars can't be simulated on Linux.
- **Does it make sense read aloud?** A machine checks that every control has a name. It can't tell whether the game can be followed by ear.
- **Does a sentence about Git teach the right thing?** A machine checks the quoted output, not the explanation around it.
