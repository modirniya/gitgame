// @vitest-environment jsdom
import { expect, it, vi } from "vitest";
import { RemoteError } from "./api.js";
import { gameScreen } from "./game.js";
import { view } from "./view.fixture.js";
import game from "./game.fixture.json";

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

it("warns before sending a pack that leaves ops unspent, and sends it on the second tap", async () => {
  const sendPack = vi.fn(async () => ({}));
  const remote = { fetchView: async () => view(), live: () => () => {}, sendPack };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  const send = () => screen.node.querySelector(".send");

  // an empty pack: all three of the day's ops unspent
  send().click();
  await settle();
  expect(sendPack).not.toHaveBeenCalled();
  expect(screen.node.querySelector(".unspent").textContent).toBe(
    "# 3 of today's 3 ops unspent: you could still add, pull, push --force",
  );
  expect(send().textContent).toBe("send anyway");
  // beside the button, not in the part that scrolls, where a phone may not be showing it
  expect(screen.node.querySelector(".unspent").closest(".hub-actions")).not.toBeNull();

  send().click();
  await settle();
  expect(sendPack).toHaveBeenCalledOnce();
  screen.leave();
});

it("ends a game on the scoreboard, with a box for a note to the maintainer", async () => {
  const over = view({ released: { day: 12, bugs: 0, production_down: false } });
  const remote = {
    fetchView: async () => over,
    live: () => () => {},
    feedback: async () => ({ body: null, max: 1000 }),
  };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  expect(screen.node.querySelector(".scoreboard h1").textContent).toBe("The release shipped.");
  expect(screen.node.querySelector(".scoreboard .scores th.you").textContent).toBe("you");
  expect(screen.node.querySelector(".scoreboard form.feedback textarea")).not.toBeNull();
  screen.leave();
});

it("shows a finished game's scoreboard to someone who held no seat in it", async () => {
  // the table's view: what anyone may see, with no seat of theirs in it
  const over = view({ released: { day: 12, bugs: 0, production_down: false }, you: null, yours: null });
  const remote = { fetchView: async () => over, live: () => () => {} };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  expect(screen.node.querySelector(".scoreboard h1").textContent).toBe("The release shipped.");
  expect(screen.node.querySelectorAll(".scoreboard .scores .you")).toHaveLength(0);
  // nor a feedback box: a note is for those who played
  expect(screen.node.querySelector(".feedback")).toBeNull();
  screen.leave();
});

it("keeps a log of every day in the Table, newest first", async () => {
  // this reader has read every day already: nothing plays back, the hub is up
  localStorage.setItem("gitgame:g1:ana", JSON.stringify({ logs: 3, opened: 4 }));
  const v = view({ day: 4, days: game.days.slice(0, 3), main: game.main, today: [] });
  const remote = { fetchView: async () => v, live: () => () => {} };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  expect(screen.node.querySelector(".view.hub")).not.toBeNull();
  expect([...screen.node.querySelectorAll(".table-panel .log h3")].map((h) => h.textContent)).toEqual([
    "day 3",
    "day 2",
    "day 1",
  ]);
  // and ends in the source of this version, the privacy policy and the terms: a link from every screen of a game
  expect(screen.node.querySelector(".table-panel .legal-foot a").textContent).toMatch(/^source of v/);
  screen.leave();
  localStorage.clear();
});

it("keeps the newer day when an older answer arrives after it", async () => {
  // two signals close together: the first fetch is still on its way when the second has answered
  const answers = [];
  let signal;
  const remote = {
    fetchView: () => new Promise((resolve) => answers.push(resolve)),
    live: (_id, f) => ((signal = f), () => {}),
  };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  signal();
  const old = view({ released: null });
  const newer = view({ version: old.version + 5, released: { day: 12, bugs: 0, production_down: false } });
  answers[1]({ ...newer, you: null, yours: null });
  await settle();
  answers[0](old);
  await settle();
  expect(screen.node.querySelector(".scoreboard h1").textContent).toBe("The release shipped.");
  screen.leave();
});

it("says whether to ask again: yes when the remote is in trouble, and never for a game that doesn't exist", async () => {
  let signal;
  let answer = () => Promise.resolve(view());
  const stop = vi.fn();
  const remote = { fetchView: () => answer(), live: (_id, f) => ((signal = f), stop) };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  expect(await signal()).not.toBe(false);

  for (const status of [0, 429, 503]) {
    answer = () => Promise.reject(new RemoteError(status, "fatal: later"));
    expect(await signal()).toBe(false);
  }
  answer = () => Promise.reject(new RemoteError(403, "fatal: no"));
  expect(await signal()).not.toBe(false);
  expect(stop).not.toHaveBeenCalled();
  screen.leave();
});

it("stops asking for a game that doesn't exist, and says so", async () => {
  const stop = vi.fn();
  const fetchView = () => Promise.reject(new RemoteError(404, "fatal: no game g1"));
  const screen = gameScreen({ remote: { fetchView, live: () => stop }, go: () => {}, id: "g1" });
  await settle();
  expect(stop).toHaveBeenCalled();
  expect(screen.node.querySelector("[role=alert]").textContent).toBe("fatal: no game g1");
  screen.leave();
});

it("keeps the guide's sentence out of the part that scrolls, at every step to the first pack sent", async () => {
  localStorage.setItem("gitgame:guided:g1", "on");
  const main = [{ id: "16bb9f2", initial: true }];
  const v = view({ day: 1, sent_today: [], main });
  v.players.ana = { ...v.players.ana, pointer: 1, behind: 0, to_push: 0 };
  const screen = gameScreen({ remote: { fetchView: async () => v, live: () => () => {} }, go: () => {}, id: "g1" });
  await settle();
  for (const n of [1, 2, 3, 4, 5]) {
    const guide = screen.node.querySelector(".hub .guide");
    expect(guide.querySelector(".guide-step").textContent).toBe(`guide · ${n} of 10`);
    expect(guide.closest(".body")).toBeNull();
    if (n < 5) screen.node.querySelector(".guide-target").click();
  }
  screen.leave();
  localStorage.clear();
});

it("answers a pack that couldn't be sent beside the button that sent it, and keeps the pack", async () => {
  const sendPack = async () => Promise.reject(new RemoteError(502, "fatal: 502"));
  const remote = { fetchView: async () => view(), live: () => () => {}, sendPack };
  const screen = gameScreen({ remote, go: () => {}, id: "g1" });
  await settle();
  const $ = (selector) => screen.node.querySelector(selector);
  $('[data-guide="pull"]').click();
  $(".send").click(); // two ops unspent: the first tap warns
  $(".send").click();
  await settle();
  // not in the part that scrolls, where a phone may not be showing it
  expect($(".hub-actions .error").textContent).toBe("fatal: 502");
  expect($(".pack .cmd").textContent).toBe("git pull -X theirs");
  // gone once the pack is worked on again
  $('.hand-rows [data-id="k1"]').click();
  expect($(".hub .error")).toBeNull();
  expect($(".receipt").textContent).toContain("git pull");
  screen.leave();
});
