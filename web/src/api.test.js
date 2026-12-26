import { describe, expect, it, vi, onTestFinished } from "vitest";
import { remote, RemoteError } from "./api.js";

function fake(status, body) {
  const calls = [];
  const fetcher = async (url, init) => {
    calls.push({ url, init });
    return { ok: status < 400, status, json: async () => body };
  };
  return { calls, api: remote(fetcher) };
}

describe("the remote", () => {
  it("creates a game with the others at this device, the bots and the day length", async () => {
    const { calls, api } = fake(201, { id: "g1" });
    await api.createGame({ hotseat: ["raj"], bots: ["bot"], dayLength: "lunch" });

    expect(calls[0].url).toBe("/api/games");
    expect(JSON.parse(calls[0].init.body)).toEqual({ hotseat: ["raj"], bots: ["bot"], day_length: "lunch" });
  });

  it("asks for a hint from a seat, as the seat this device holds", async () => {
    const { calls, api } = fake(200, { ops: [{ op: "pull" }] });
    expect(await api.hint("g1", "raj")).toEqual({ ops: [{ op: "pull" }] });
    expect(calls[0].url).toBe("/api/games/g1/hint?seat=raj");
  });

  it("asks for a guided game only when it is one", async () => {
    const { calls, api } = fake(201, { id: "g1" });
    await api.createGame({ bots: ["bot"], dayLength: "lunch", guided: true });
    await api.createGame({ bots: ["bot"], dayLength: "lunch", guided: false });

    expect(JSON.parse(calls[0].init.body)).toEqual({ hotseat: [], bots: ["bot"], day_length: "lunch", guided: true });
    expect(JSON.parse(calls[1].init.body)).not.toHaveProperty("guided");
  });

  it("fetches the view from a seat, the name escaped, or from the device's own seat", async () => {
    const { calls, api } = fake(200, {});
    await api.fetchView("g1", "ana & raj");
    await api.fetchView("g1");
    expect(calls.map((c) => c.url)).toEqual(["/api/games/g1?seat=ana%20%26%20raj", "/api/games/g1"]);
  });

  it("knows who this device is, or that it is nobody yet, signs it in, and out", async () => {
    const me = { player: { id: "p1", handle: "quiet-otter-42", github: null }, link_github: false };
    expect(await fake(200, me).api.me()).toEqual(me);
    expect(await fake(401, { error: "fatal: not signed in" }).api.me()).toBeNull();

    const from = fake(200, me);
    await from.api.me("notification");
    expect(from.calls[0].url).toBe("/api/session?via=notification");

    const { calls, api } = fake(201, me);
    expect(await api.join()).toEqual(me);
    await api.signOut();
    expect(calls.map((c) => [c.url, c.init.method])).toEqual([
      ["/api/players", "POST"],
      ["/api/session", "DELETE"],
    ]);
  });

  it("marks a rejected pack as stale, in the remote's own words", async () => {
    const message = " ! [rejected]        main -> main (fetch first)";
    const { api } = fake(409, { error: message });
    const error = await api.sendPack("g1", { seat: "ana", version: 2, ops: [] }).catch((e) => e);

    expect(error).toBeInstanceOf(RemoteError);
    expect(error.stale).toBe(true);
    expect(error.message).toBe(message);
  });

  it("says so when the remote can't be reached", async () => {
    const api = remote(async () => {
      throw new TypeError("Failed to fetch");
    });
    await expect(api.fetchView("g1")).rejects.toThrow(/unable to access the remote/);
  });

  it("watches a game: every signal is a refetch, and the stream closes after the release", () => {
    let source;
    class Source {
      constructor(url) {
        this.url = url;
        this.listeners = {};
        this.closed = false;
        source = this;
      }
      addEventListener(type, f) {
        this.listeners[type] = f;
      }
      close() {
        this.closed = true;
      }
    }

    const signals = [];
    remote(async () => ({})).live("g1", () => signals.push("refetch"), Source);
    expect(source.url).toBe("/api/games/g1/live");

    source.listeners.refetch({ data: '{"over":false}' });
    expect(source.closed).toBe(false);
    source.listeners.refetch({ data: '{"over":true}' });
    expect(signals).toEqual(["refetch", "refetch"]);
    expect(source.closed).toBe(true);
  });

  // a stand-in EventSource whose every instance is kept, and a clock that only moves when told
  function streams() {
    vi.useFakeTimers();
    onTestFinished(() => vi.useRealTimers());
    const sources = [];
    class Source {
      constructor() {
        this.listeners = {};
        this.closed = false;
        sources.push(this);
      }
      addEventListener(type, f) {
        this.listeners[type] = f;
      }
      close() {
        this.closed = true;
      }
      refetch(over = false) {
        this.listeners.refetch({ data: JSON.stringify({ over }) });
      }
      drop() {
        this.listeners.error();
      }
    }
    return { sources, Source };
  }

  it("opens a stream again whatever ended it, waiting longer each time", () => {
    const { sources, Source } = streams();
    vi.spyOn(Math, "random").mockReturnValue(0.999999);
    onTestFinished(() => vi.restoreAllMocks());
    let signals = 0;
    const stop = remote(async () => ({})).live("g1", () => signals++, Source);

    // up to 8 seconds, then 16, 32, and never more than a minute
    for (const [k, seconds] of [8, 16, 32, 60, 60].entries()) {
      sources[k].drop();
      // the browser must not try by itself as well
      expect(sources[k].closed).toBe(true);
      vi.advanceTimersByTime(seconds * 1000 - 100);
      expect(sources).toHaveLength(k + 1);
      vi.advanceTimersByTime(100);
      expect(sources).toHaveLength(k + 2);
    }

    // back: the first event is a refetch like any other, and the next failure waits the short time again
    sources[5].refetch();
    expect(signals).toBe(1);
    sources[5].drop();
    vi.advanceTimersByTime(8_000);
    expect(sources).toHaveLength(7);

    // leaving the screen while waiting opens nothing more
    sources[6].drop();
    stop();
    vi.advanceTimersByTime(120_000);
    expect(sources).toHaveLength(7);
  });

  it("spreads the tabs that a restart dropped at the same instant", () => {
    const { sources, Source } = streams();
    const stops = Array.from({ length: 1000 }, () => remote(async () => ({})).live("g1", () => {}, Source));
    for (const source of [...sources]) source.drop();

    vi.advanceTimersByTime(999);
    expect(sources).toHaveLength(1000);
    let most = 0;
    for (let s = 0, before = 1000; s < 7; s++, before = sources.length) {
      vi.advanceTimersByTime(1000);
      most = Math.max(most, sources.length - before);
    }
    vi.advanceTimersByTime(1);
    expect(sources).toHaveLength(2000);
    // a seventh of them each second, give or take
    expect(most).toBeLessThan(220);
    for (const stop of stops) stop();
  });

  it("asks again when what a signal fetched failed, also after the stream has ended", async () => {
    const { sources, Source } = streams();
    // the longest waits, or two short ones could both fit in the first
    vi.spyOn(Math, "random").mockReturnValue(0.999999);
    onTestFinished(() => vi.restoreAllMocks());
    const answers = [false, false, true];
    let asked = 0;
    const stop = remote(async () => ({})).live("g1", async () => answers[asked++], Source);

    sources[0].refetch(true);
    await vi.advanceTimersByTimeAsync(0);
    expect(asked).toBe(1);
    await vi.advanceTimersByTimeAsync(8_000);
    expect(asked).toBe(2);
    await vi.advanceTimersByTimeAsync(16_000);
    expect(asked).toBe(3);
    // answered: nothing more to ask
    await vi.advanceTimersByTimeAsync(300_000);
    expect(asked).toBe(3);
    stop();
  });

  it("asks nothing more once the screen is left, even if the answer was on its way", async () => {
    const { sources, Source } = streams();
    let answer;
    let asked = 0;
    const stop = remote(async () => ({})).live("g1", () => (asked++, new Promise((r) => (answer = r))), Source);
    sources[0].refetch();
    stop();
    answer(false);
    await vi.advanceTimersByTimeAsync(300_000);
    expect(asked).toBe(1);
  });
});
