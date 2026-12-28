// Many tables play at once while the server is killed and started again, over and over. Afterwards every pack the
// remote accepted must be in the log once, every day closed once, and every game released. It needs a local Postgres,
// `psql`, and the release (server/README.md, "Killing the server"):
//   node test/kills/run.mjs [--seed 7] [--kills 10] [--tables 60] [--live 3s] [--release path] [--keep]
// The seed decides who sits where, what they send and when each kill comes. How the machine interleaves the requests
// is its own affair, so a seed plays the same plan again, not the same microseconds.
import { parseArgs } from "node:util";
import { check } from "./log.mjs";
import { device, remote, sleep } from "./remote.mjs";
import { KINDS, play, random } from "./table.mjs";

const { values: given } = parseArgs({
  options: {
    seed: { type: "string", default: String(Math.floor(Math.random() * 2 ** 31)) },
    kills: { type: "string", default: "10" },
    tables: { type: "string", default: "60" },
    live: { type: "string", default: "3s" },
    release: { type: "string" },
    keep: { type: "boolean", default: false },
  },
});
const seed = Number(given.seed);
const kills = Number(given.kills);
// A day whose job was running when the server died is closed by Oban's Lifeline, which waits 5 minutes and looks once
// a minute; a game may need that once more. Longer without any game ending is a game that never ends.
const PATIENCE = 13 * 60_000;

console.log(`seed ${seed}: ${kills} kills, ${given.tables} tables at a time, live days of ${given.live}`);
const name = `gitgame_kills_${seed}_${process.pid}`;
const run = {
  remote: remote(name, { live: given.live, ...(given.release && { release: given.release }) }),
  packs: new Map(),
  tables: [],
  problems: [],
  waiting: 0,
};
const rand = random(seed);
const count = { kills: 0, terms: 0, in_flight: 0, jobs_cut_short: 0 };
const cutShort = new Set();
let killing = true;

// As one table is released the next gathers, until the last kill: there is always someone mid-pack.
let seated = 0;
async function chair() {
  while (killing) {
    const n = ++seated;
    const kinds = Object.keys(KINDS);
    await play(run, n, kinds[n % kinds.length], seed * 1000 + n);
  }
}

async function kill() {
  for (let i = 0; i < kills; i++) {
    // so many packs after the start, and a moment more: anywhere in the middle of what they set off
    const after = run.packs.size + 1 + Math.floor(rand() * 400);
    const by = Date.now() + 10_000;
    while (run.packs.size < after && Date.now() < by) await sleep(1);
    await sleep(rand() * 40);
    count.in_flight += run.waiting;
    // most die at once, as when the machine is lost; the rest are asked to stop, as a deploy does
    const signal = rand() < 0.8 ? "SIGKILL" : "SIGTERM";
    count[signal === "SIGKILL" ? "kills" : "terms"]++;
    await run.remote.stop(signal);
    for (const { id } of run.remote.rows("SELECT id FROM oban_jobs WHERE state = 'executing'")) cutShort.add(id);
    count.jobs_cut_short = cutShort.size;
    // usually back at once; sometimes after several deadlines have passed
    await sleep(rand() < 0.7 ? rand() * 500 : rand() * 8000);
    await run.remote.start();
  }
  killing = false;
}

async function settle(playing) {
  let ended = false;
  playing.then(() => (ended = true));
  for (let done = -1, since = Date.now(); !ended; await sleep(200)) {
    const now = run.tables.filter((t) => t.released).length;
    if (now !== done) [done, since] = [now, Date.now()];
    if (!killing && Date.now() - since > PATIENCE) {
      for (const t of run.tables.filter((t) => !t.released))
        run.problems.push(`table ${t.n} (${t.kind}): game ${t.id} was never released`);
      return;
    }
  }
}

run.remote.create();
await run.remote.start();
const began = Date.now();
const killer = kill();
const playing = Promise.all([killer, ...Array.from({ length: Number(given.tables) }, chair)]);
await settle(playing);

// who had left when a day opened is in the replay of the day before it
const stranger = device("2001:db8:ffff::1", run);
async function leavers(id, day) {
  const { status, body } = await stranger("GET", `/games/${id}/days/${day - 1}`);
  if (status !== 200) run.problems.push(`game ${id}: its day ${day - 1} can't be replayed: ${status}`);
  return new Set(Object.keys(body.players ?? {}).filter((seat) => body.players[seat].left));
}
const seconds = { live: parseInt(given.live), lunch: 24 * 3600 };
const found = await check(run, seconds, leavers);
await run.remote.stop("SIGTERM");

console.log({ ...count, ...found, minutes: ((Date.now() - began) / 60_000).toFixed(1) });
if (run.problems.length) {
  console.log(`${run.problems.length} problems; the first of them:`);
  for (const problem of run.problems.slice(0, 20)) console.log(`  ${problem}`);
  console.log(`play it again with --seed ${seed}; its database ${name} and ${run.remote.log} are still there`);
  process.exit(1);
}
if (!given.keep) run.remote.drop();
console.log("every accepted pack is in the log once, every day closed once, every game was released");
process.exit(0);
