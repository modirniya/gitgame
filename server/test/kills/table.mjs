// One table: it gathers, plays to the release, and writes down what the remote told it. Everyone who plays today
// sends two packs at the same instant. After an answer is lost, they do what people do: look again, and send again
// if the day is still open.
import { device, sleep } from "./remote.mjs";

// Who sits there. `plays` is how likely each person is to play on a given day; `days` is the day length: with
// "lunch" only a full set of packs closes the day, with "live" the deadline does too.
export const KINDS = {
  everyone: { people: 5, bots: 0, plays: 1, days: "lunch" },
  someone_forgets: { people: 5, bots: 0, plays: 0.75, days: "live" },
  with_bots: { people: 3, bots: 2, plays: 0.9, days: "live" },
  one_device: { people: 5, bots: 0, plays: 0.9, days: "live", hotseat: true },
  nobody_came_back: { people: 2, bots: 0, plays: 0, days: "live" },
};

/** Numbers from a seed (mulberry32): `rand()` in 0..1. */
export function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// For JSON.stringify: an object's keys in one order, since the server's own order is new each time it starts.
const inOrder = (_, v) =>
  v && typeof v === "object" && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort()) : v;

const pick = (rand, list) => list[Math.floor(rand() * list.length)];

// A pack someone could send from this view; whether its ops work out is the remote's to say. `tag` goes in the first
// op's "why", which the log keeps, so each pack can be told from every other.
function pack(rand, view, tag) {
  const { hand } = view.you;
  const cards = hand.filter((c) => c.kind === "commit");
  const target = pick(rand, view.main).id;
  const ship = [
    { op: "commit", message: pick(rand, ["fix typo", "wip", "", "修正", "feat: ship it"]) },
    { op: "push" },
  ];
  const ops = pick(rand, [
    cards.length ? [{ op: "add", cards: [pick(rand, cards).id] }, ...ship] : ship,
    [{ op: "pull" }, ...ship],
    [{ op: "pull", rebase: rand() < 0.5, strategy: pick(rand, ["ours", "theirs", "resolve"]) }, { op: "push" }],
    [{ op: "blame", target }, { op: "push" }],
    [{ op: "revert", target }, { op: "pull" }],
    [{ op: "force" }],
    [{ op: "arm", trap: "reflog" }, { op: "push" }],
    [{ op: "push" }, { op: "tag" }],
  ]);
  const discard = hand.length && rand() < 0.2 ? [pick(rand, hand).id] : [];
  return { ops: [{ ...ops[0], why: tag }, ...ops.slice(1)], discard };
}

/** Plays table number `n` of kind `kind`; `run` is shared by all tables: the remote, the counts, what went wrong. */
export async function play(run, n, kind, seed) {
  const { people, bots, plays, days, hotseat } = KINDS[kind];
  const rand = random(seed);
  const wrong = (what) => run.problems.push(`table ${n} (${kind}): ${what}`);
  const address = `2001:db8:${n.toString(16)}::1`;
  const devices = Array.from({ length: hotseat ? 1 : people }, () => device(address, run));

  // Asks until there is an answer, for what is safe to ask twice.
  async function sure(ask, ...request) {
    for (;;) {
      while (!run.remote.up) await sleep(20);
      const answer = await ask(...request);
      if (answer.status >= 500) wrong(`${request.slice(0, 2)}: ${answer.status} ${answer.body.error}`);
      if (answer.status > 0 && answer.status < 500) return answer.body;
      await sleep(20);
    }
  }

  async function gather() {
    const handles = await Promise.all(devices.map(async (d) => (await sure(d, "POST", "/players")).player.handle));
    if (hotseat) {
      const seats = ["b", "c", "d", "e"];
      const game = { hotseat: seats, day_length: days, seed: Math.floor(rand() * 2 ** 53) };
      for (let id; ;) {
        await devices[0]("POST", "/games", game);
        id = (await sure(devices[0], "GET", "/games")).games[0]?.id;
        if (id) return { id, seats: [handles[0], ...seats] };
      }
    }
    const { code } = await sure(devices[0], "POST", "/rooms");
    await sure(devices[0], "PATCH", `/rooms/${code}`, { bots, day_length: days });
    await Promise.all(devices.map((d) => sure(d, "POST", `/rooms/${code}/join`)));
    for (;;) {
      // the host's button, pressed three times at once
      await Promise.all([1, 2, 3].map(() => devices[0]("POST", `/rooms/${code}/start`)));
      const room = await sure(devices[0], "GET", `/rooms/${code}`);
      if (room.game_id) return { id: room.game_id, seats: handles };
    }
  }

  const { id, seats } = await gather();
  const table = { id, n, kind, released: false };
  run.tables.push(table);
  const people_ = seats.map((seat, i) => ({ seat, ask: devices[i] ?? devices[0], shown: [] }));
  const look = ({ ask, seat }) => sure(ask, "GET", `/games/${id}?seat=${encodeURIComponent(seat)}`);

  // A day that has closed is history: whoever saw it once must see the same again, whatever happened in between.
  function remember(person, view) {
    view.days.forEach((day, i) => {
      const now = JSON.stringify(day, inOrder);
      person.shown[i] ??= now;
      if (person.shown[i] !== now) wrong(`day ${day.day} of ${id} changed after ${person.seat} had seen it`);
    });
  }

  async function send(person, view, tag, body) {
    const { status, body: answer } = await person.ask("POST", `/games/${id}/packs`, {
      version: view.version,
      seat: person.seat,
      ...body,
    });
    run.packs.set(tag, { id, player: person.seat, day: view.day, sent: view.version, status, version: answer.version });
    if (![0, 202, 409].includes(status)) wrong(`a pack for ${id} was answered ${status}: ${answer.error}`);
    return status;
  }

  for (let tries = 0, day = 0, playing; ; tries++) {
    const views = await Promise.all(people_.map(look));
    people_.forEach((person, i) => remember(person, views[i]));
    if (views[0].released) return void (table.released = true);
    // who plays today is settled once a day; the rest of the table waits for them, or for the deadline
    if (views[0].day !== day) [day, playing] = [views[0].day, people_.map(() => rand() < plays)];
    const packs = people_.flatMap((person, i) =>
      playing[i] && !views[i].you.left && views[i].day === day
        ? [0, 1].map((k) => {
            const tag = `${n}.${day}.${i}.${k}.${tries}`;
            return [person, views[i], tag, pack(rand, views[i], tag)];
          })
        : [],
    );
    const answers = await Promise.all(packs.map((p) => send(...p)));
    // everyone who meant to play has been answered: nothing to do until the day closes
    if (!answers.includes(0) && plays < 1) playing = people_.map(() => false);
    if (!packs.length) await sleep(500);
  }
}
