// The remote's JSON API (server/lib/gitgame_web/router.ex), and nothing else: every call is a fetch, every answer is
// the view as the server sends it. There is no client-side game state to reconnect (charter decision 9), so any error
// is a message to show and, when the pack was stale, a reason to fetch again.

/** An answer from the remote that wasn't a success. `message` is the remote's own words, usually Git's. */
export class RemoteError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
    // 409 after a pack: the day moved on while it was being written (`! [rejected] ... (fetch first)`)
    this.stale = status === 409;
    // no answer, too many requests, or a server or proxy in trouble: asking again later may do
    this.passing = status === 0 || status === 429 || status >= 500;
  }
}

async function call(fetcher, path, init) {
  let response;
  try {
    response = await fetcher(`/api${path}`, {
      ...init,
      headers: { accept: "application/json", "content-type": "application/json" },
    });
  } catch {
    throw new RemoteError(0, "fatal: unable to access the remote: could not connect to server");
  }

  const body = await response.json().catch(() => ({}));
  if (!response.ok) throw new RemoteError(response.status, body.error || `fatal: ${response.status}`);
  return body;
}

// A stream that ends is opened again here, whatever ended it. The browser would do it only for a dropped connection, not
// for an answer that isn't a stream, such as a proxy's 502 while the server restarts; and it would do it after the same
// few seconds in every tab, so a restart would bring everyone back at once. Here each waits a time of its own: between a
// second and eight, then up to twice as long each time, a minute at most, until the remote says something.
const SOONEST = 1_000;
const FIRST = 8_000;
const LONGEST = 60_000;

function patience() {
  let longest = FIRST;
  return {
    next() {
      const wait = SOONEST + Math.random() * (longest - SOONEST);
      longest = Math.min(longest * 2, LONGEST);
      return wait;
    },
    reset: () => (longest = FIRST),
  };
}

// `signal` fetches, and answers false (or a promise of it) if that failed in a way that may pass: it is then run again
// after a wait, even if the stream has nothing more to say.
function watch(url, signal, Source = globalThis.EventSource) {
  if (!Source) return () => {};
  let source;
  let reopening;
  let asking;
  let stopped = false;
  const toOpen = patience();
  const toAsk = patience();

  async function ask() {
    clearTimeout(asking);
    const failed = (await signal()) === false;
    if (stopped) return;
    if (!failed) return toAsk.reset();
    clearTimeout(asking);
    asking = setTimeout(ask, toAsk.next());
  }

  function open() {
    const opened = new Source(url);
    source = opened;
    opened.addEventListener("refetch", (e) => {
      toOpen.reset();
      if (JSON.parse(e.data).over) opened.close();
      ask();
    });
    opened.addEventListener("error", () => {
      opened.close();
      clearTimeout(reopening);
      if (!stopped) reopening = setTimeout(open, toOpen.next());
    });
  }

  open();
  return () => {
    stopped = true;
    clearTimeout(reopening);
    clearTimeout(asking);
    source.close();
  };
}

export function remote(fetcher = globalThis.fetch.bind(globalThis)) {
  return {
    /**
     * Who this device is signed in as, `{player, link_github}`, or null. The session is an HttpOnly cookie the page never
     * sees (ADR-0005); `link_github` says whether this remote can link a GitHub account.
     */
    me: (via) =>
      call(fetcher, via ? `/session?via=${encodeURIComponent(via)}` : "/session").catch((e) => {
        if (e.status === 401) return null;
        throw e;
      }),

    /** Sign this device in as a new anonymous player; a device already signed in gets its own player back. */
    join: () => call(fetcher, "/players", { method: "POST" }),

    /** Sign this device out. */
    signOut: () => call(fetcher, "/session", { method: "DELETE" }),

    /**
     * A new game: you take the first seat, `hotseat` names the other people at this device, and the remote plays the
     * `bots`. A `guided` game, a player's first, is dealt so that their first push lands (M15h). The answer is the
     * game from your seat.
     */
    createGame: ({ hotseat = [], bots = [], dayLength = "live", seed, guided = false }) =>
      call(fetcher, "/games", {
        method: "POST",
        body: JSON.stringify({
          hotseat,
          bots,
          day_length: dayLength,
          ...(seed != null && { seed }),
          ...(guided && { guided }),
        }),
      }),

    /** Reminders by email (ADR-0006): `{email: {address, confirmed, digest} | null, available}`, set, removed. */
    emailSettings: () => call(fetcher, "/email"),
    setEmail: (address, digest) =>
      call(fetcher, "/email", { method: "PUT", body: JSON.stringify({ address, digest }) }),
    removeEmail: () => call(fetcher, "/email", { method: "DELETE" }).then(() => ({ email: null, available: true })),

    /** The key a browser subscribes to reminders with (ADR-0006), or null if this remote doesn't send them. */
    pushKey: () =>
      call(fetcher, "/push").then(
        (r) => r.public_key,
        (e) => {
          if (e.status === 404) return null;
          throw e;
        },
      ),

    /** Hand a browser's push subscription to the remote. */
    subscribePush: (subscription) =>
      call(fetcher, "/push/subscriptions", { method: "POST", body: JSON.stringify(subscription) }),

    /** Your games (M9c): every game this device's player holds a seat in, those waiting on their pack first. */
    listGames: () => call(fetcher, "/games").then((r) => r.games),

    /** The game from a seat this device holds (`seat`, or its first), or the table's view if it holds none. */
    fetchView: (id, seat) =>
      call(fetcher, `/games/${encodeURIComponent(id)}${seat ? `?seat=${encodeURIComponent(seat)}` : ""}`),

    /** What a good player would write today from `seat` (M15k): the bot's own policy on that seat's view, `{ops}`. */
    hint: (id, seat) =>
      call(fetcher, `/games/${encodeURIComponent(id)}/hint${seat ? `?seat=${encodeURIComponent(seat)}` : ""}`),

    /** A replay: the view as it stood when `day` closed (0: as created), folded by the remote from the log. */
    fetchDay: (id, day, seat) =>
      call(fetcher, `/games/${encodeURIComponent(id)}/days/${day}${seat ? `?seat=${encodeURIComponent(seat)}` : ""}`),

    /**
     * Watch a game: `signal()` runs whenever the remote says to refetch, which it does on connecting and after every
     * write; the stream closes itself after the release. A stream that drops is opened again, and that is just one
     * more refetch. If `signal` answers false, what it fetched failed, and it runs again later. Returns a function
     * that stops watching.
     */
    live: (id, signal, Source) => watch(`/api/games/${encodeURIComponent(id)}/live`, signal, Source),

    /** Rooms (M9): open one, look at it, join it, set it up (host), start its game (host). Each answers with the room. */
    openRoom: () => call(fetcher, "/rooms", { method: "POST" }),
    fetchRoom: (code) => call(fetcher, `/rooms/${encodeURIComponent(code)}`),
    joinRoom: (code) => call(fetcher, `/rooms/${encodeURIComponent(code)}/join`, { method: "POST" }),
    updateRoom: (code, { bots, dayLength }) =>
      call(fetcher, `/rooms/${encodeURIComponent(code)}`, {
        method: "PATCH",
        body: JSON.stringify({ bots, day_length: dayLength }),
      }),
    startRoom: (code) => call(fetcher, `/rooms/${encodeURIComponent(code)}/start`, { method: "POST" }),
    /** Watch a room, as `live` watches a game; its stream closes once the game has started. */
    liveRoom: (code, signal, Source) => watch(`/api/rooms/${encodeURIComponent(code)}/live`, signal, Source),

    /** Your note on a game once it's over (M13b): `{body, max}`, `body` null until you've left one; and leaving it. */
    feedback: (id) => call(fetcher, `/games/${encodeURIComponent(id)}/feedback`),
    sendFeedback: (id, body) =>
      call(fetcher, `/games/${encodeURIComponent(id)}/feedback`, { method: "PUT", body: JSON.stringify({ body }) }),

    /** Send, or replace, today's pack for `seat`. `version` is the one the pack was written against. */
    sendPack: (id, { seat, version, ops, discard = [] }) =>
      call(fetcher, `/games/${encodeURIComponent(id)}/packs`, {
        method: "POST",
        body: JSON.stringify({ seat, version, ops, discard }),
      }),
  };
}
