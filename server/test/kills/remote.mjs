// The remote under test: the release, on a scratch database of its own, killed and started again by the test. Its
// rules are the game's own with shorter days, so that days close at their deadlines within a test's patience.
import { execFileSync, spawn } from "node:child_process";
import { cpSync, mkdtempSync, openSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const SERVER = new URL("../..", import.meta.url).pathname;
const PORT = process.env.PORT || "4100";
const BASE = `http://127.0.0.1:${PORT}/api`;
const pg = {
  user: process.env.PGUSER || process.env.USER,
  password: process.env.PGPASSWORD || "postgres",
  host: process.env.PGHOST || "localhost",
  port: process.env.PGPORT || "5432",
};
// this test makes and drops databases, and kills what it plays on: never anywhere but here
if (!["localhost", "127.0.0.1", "::1"].includes(pg.host))
  throw new Error(`PGHOST is ${pg.host}: only a local Postgres`);

export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

export function remote(name, { live, release = join(SERVER, "_build/prod/rel/gitgame") }) {
  const files = mkdtempSync(join(tmpdir(), "gitgame-kills-"));
  const log = join(files, "server.log");
  cpSync(join(SERVER, "../rules"), files, { recursive: true });
  const online = JSON.parse(readFileSync(join(files, "online.json"), "utf8"));
  // "lunch" becomes too long to matter: those days close only because every pack is in
  Object.assign(online.day.lengths, { live, lunch: "24h" });
  writeFileSync(join(files, "online.json"), JSON.stringify(online));

  const env = {
    ...process.env,
    PORT,
    DATABASE_URL: `ecto://${pg.user}:${encodeURIComponent(pg.password)}@${pg.host}:${pg.port}/${name}`,
    SECRET_KEY_BASE: "only-for-a-server-that-lives-as-long-as-one-test".repeat(2),
    PHX_HOST: "localhost",
    // its own name, so that it can run beside another
    RELEASE_NODE: `gitgame-kills-${PORT}`,
    // each table asks from an address of its own, named in the header the host's proxy would set
    FLY_APP_NAME: "gitgame-kills",
    GITGAME_RULES_DIR: files,
    GITGAME_STORAGE_MB: "20000",
  };
  const psql = (database, sql) =>
    execFileSync("psql", ["-h", pg.host, "-p", pg.port, "-U", pg.user, "-d", database, "-XAtqc", sql], {
      env: { ...process.env, PGPASSWORD: pg.password },
      maxBuffer: 2 ** 30,
      encoding: "utf8",
    });
  let process_ = null;

  return {
    log,
    up: false,
    create() {
      psql("postgres", `CREATE DATABASE "${name}"`);
      // a commit takes 10 ms, as on a slower disk than a test machine's: long enough for the server to die in it
      psql("postgres", `ALTER DATABASE "${name}" SET commit_delay = 10000`);
      psql("postgres", `ALTER DATABASE "${name}" SET commit_siblings = 0`);
      execFileSync(join(release, "bin/migrate"), { env, stdio: "ignore" });
    },
    /** Every row `sql` selects, as objects. */
    rows: (sql) => JSON.parse(psql(name, `SELECT coalesce(json_agg(x), '[]') FROM (${sql}) x`)),
    async start() {
      const out = openSync(log, "a");
      // a group of its own, so that a kill takes all of it, at once
      process_ = spawn(join(release, "bin/server"), { cwd: files, env, detached: true, stdio: ["ignore", out, out] });
      for (let i = 0; i < 600; i++) {
        const health = await fetch(`${BASE}/health`).catch(() => null);
        if (health?.ok) return void (this.up = true);
        await sleep(50);
      }
      throw new Error(`the server did not start: see ${log}`);
    },
    async stop(signal) {
      this.up = false;
      const gone = new Promise((done) => process_.once("exit", done));
      process.kill(-process_.pid, signal);
      await gone;
    },
    drop() {
      psql("postgres", `DROP DATABASE "${name}" WITH (FORCE)`);
      rmSync(files, { recursive: true });
    },
  };
}

/** One person's device: it keeps its cookie, and says `status: 0` when the server went away before it answered. */
export function device(address, count) {
  let cookie;
  return async function ask(method, path, body) {
    count.waiting++;
    try {
      const response = await fetch(BASE + path, {
        method,
        headers: { "content-type": "application/json", "fly-client-ip": address, ...(cookie && { cookie }) },
        body: body && JSON.stringify(body),
      });
      cookie = response.headers.get("set-cookie")?.split(";")[0] ?? cookie;
      return { status: response.status, body: await response.json() };
    } catch {
      return { status: 0, body: {} };
    } finally {
      count.waiting--;
    }
  };
}
