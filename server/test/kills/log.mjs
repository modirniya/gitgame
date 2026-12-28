// What must be true of the log once the server has been killed and started again any number of times. The players'
// side of it, what each was told, comes from table.mjs; the rest is in the database.

const EVENTS = `SELECT game_id AS id, seq, type, day, player, extract(epoch FROM inserted_at) AS at,
  payload->'ops'->0->>'why' AS tag FROM game_events ORDER BY game_id, seq`;
const JOBS = `SELECT args->>'game_id' AS id, (args->>'day')::int AS day, count(*)::int AS n
  FROM oban_jobs WHERE worker = 'GitGame.Games.CloseDay' GROUP BY 1, 2`;

/**
 * Checks every game in the database. `leavers(id, day)` says who had left the company when `day` opened. Resolves to
 * the numbers worth reading, with what is wrong added to `problems`.
 */
export async function check({ remote, packs, tables, problems }, seconds, leavers) {
  const games = new Map(remote.rows("SELECT id, seats, bots, day_length FROM games").map((g) => [g.id, g]));
  for (const game of games.values()) Object.assign(game, { events: [], jobs: new Map() });
  for (const event of remote.rows(EVENTS)) games.get(event.id).events.push(event);
  for (const job of remote.rows(JOBS)) games.get(job.id).jobs.set(job.day, job.n);

  const known = new Set(tables.map((t) => t.id));
  const strangers = [...games.keys()].filter((id) => !known.has(id));
  if (strangers.length) problems.push(`games that no table was told of: ${strangers}`);

  const late = [];
  for (const game of games.values()) late.push(...(await checkGame(game, seconds, leavers, problems)));
  const lost = checkPacks(packs, games, problems);
  const days = [...games.values()].flatMap((g) => g.events.filter((e) => e.type === "day_closed"));
  return { games: games.size, days: days.length, deadlines: late.length, latest: Math.max(0, ...late), ...lost };
}

// One game's log, read from the start. Returns how late each day that waited for its deadline was closed.
async function checkGame({ id, seats, bots, day_length, events, jobs }, seconds, leavers, problems) {
  const wrong = (what) => problems.push(`game ${id}: ${what}`);
  const late = [];
  let day = 1;
  let opened = events[0]?.at;
  let left = await leavers(id, day);
  let sent = new Set();
  let full = false; // whether the pack just read was the last one the open day was waiting for

  if (events[0]?.type !== "game_created") wrong("its log does not start with its creation");
  for (const [i, event] of events.entries()) {
    if (event.seq !== i + 1) return (wrong(`event ${i + 1} is numbered ${event.seq}`), late);
    if (i === 0) continue;
    if (event.day !== day) wrong(`${event.type} of day ${event.day} at ${event.seq}, while day ${day} was open`);
    if (full && event.type !== "day_closed") wrong(`every pack of day ${day} was in, and it stayed open`);
    if (event.type === "pack_sent") {
      if (left.has(event.player)) wrong(`${event.player} had left, and sent a pack on day ${day}`);
      if (bots.includes(event.player) && sent.has(event.player)) wrong(`${event.player} sent day ${day} twice`);
      sent.add(event.player);
      full = seats.every((seat) => left.has(seat) || sent.has(seat));
    } else {
      const after = event.at - opened - seconds[day_length];
      if (!full && after < 0) wrong(`day ${day} closed ${-after} s early, without every pack`);
      if (!full) late.push(after);
      const missing = bots.filter((bot) => !left.has(bot) && !sent.has(bot));
      if (missing.length) wrong(`${missing} sent nothing on day ${day}`);
      if (jobs.get(day) !== 1) wrong(`day ${day} has ${jobs.get(day) ?? 0} jobs to close it, not 1`);
      [day, opened, sent, full] = [day + 1, event.at, new Set(), false];
      left = await leavers(id, day);
    }
  }
  if (events.at(-1).type !== "day_closed" || full) wrong("its log goes on after its last day");
  if (jobs.size !== day - 1) wrong(`${jobs.size} jobs to close its ${day - 1} days`);
  return late;
}

// Every pack by what its sender was told: accepted, it is in the log once, on the day it was written for; refused, it
// is not there; and when the answer was lost, it is there once or not at all.
function checkPacks(packs, games, problems) {
  const kept = new Map();
  const closes = new Map();
  for (const event of [...games.values()].flatMap((g) => g.events)) {
    if (event.type === "day_closed") closes.set(`${event.id} ${event.seq}`, event.day);
    if (event.type === "pack_sent" && packs.has(event.tag))
      kept.set(event.tag, [...(kept.get(event.tag) ?? []), event]);
  }
  const count = { accepted: 0, refused: 0, unanswered: 0, unanswered_but_kept: 0 };
  for (const [tag, pack] of packs) {
    const wrong = (what) => problems.push(`pack ${tag} of ${pack.player} in ${pack.id}: ${what}`);
    const found = kept.get(tag) ?? [];
    if (found.length > 1) wrong(`in the log ${found.length} times`);
    for (const e of found)
      if (e.id !== pack.id || e.player !== pack.player || e.day !== pack.day)
        wrong(`written for day ${pack.day}, kept as ${e.player}'s for day ${e.day} of ${e.id}`);
    if (pack.status === 202) {
      count.accepted++;
      if (!found.length) wrong("accepted, and not in the log");
      if (pack.version !== pack.sent && closes.get(`${pack.id} ${pack.version}`) !== pack.day)
        wrong(`told that it closed day ${pack.day} at ${pack.version}, which it did not`);
    } else if (pack.status === 0) {
      count.unanswered++;
      count.unanswered_but_kept += found.length;
    } else {
      count.refused++;
      if (found.length) wrong(`refused with ${pack.status}, and in the log`);
    }
  }
  return count;
}
