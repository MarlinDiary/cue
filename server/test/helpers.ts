// What the tests share: the server run.sh started, its database, and signatures like the App Store's.
import { readdirSync, readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

export const base = process.env.CUE_SERVER!;
const work = process.env.CUE_WORK!;
export const certificates = JSON.parse(readFileSync(`${work}/certificates.json`, 'utf8'));

let failures = 0;
export function check(ok: unknown, what: string, found?: unknown): void {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}${found === undefined ? '' : ` (${typeof found === 'string' ? found : JSON.stringify(found)})`}`);
  if (!ok) failures++;
}
export function finish(): never {
  console.log(failures ? `${failures} failed` : 'all passed');
  process.exit(failures ? 1 : 0);
}

export const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
/** Waits until `done` holds, for a few seconds at most. */
export async function until(done: () => boolean, ms = 8_000): Promise<boolean> {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) if (done()) return true;
  return done();
}

/** Asks `times` times, forty at once: `wrangler dev` itself drops some beyond that. */
export async function often<Answer>(times: number, ask: (n: number) => Promise<Answer>): Promise<Answer[]> {
  const answers: Answer[] = [];
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(times, 40) }, async () => {
    while (next < times) {
      const n = next++;
      answers[n] = await ask(n);
    }
  }));
  return answers;
}

export const POINT = 27_000;

const folder = `${work}/state/v3/d1/miniflare-D1DatabaseObject`;
const file = readdirSync(folder).find((name) => name.endsWith('.sqlite') && name !== 'metadata.sqlite')!;
const database = new DatabaseSync(`${folder}/${file}`);
database.exec('PRAGMA busy_timeout = 5000');
/** The server's own database, asked beside it. */
export const rows = (query: string, ...values: any[]): any[] => database.prepare(query).all(...values);
export const run = (query: string, ...values: any[]) => database.prepare(query).run(...values);

/** An account of the app's, made up as the app makes them. */
export class Account {
  readonly id = crypto.randomUUID();
  readonly headers = { Authorization: `Bearer ${this.id}.${Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString('base64url')}`,
    'Content-Type': 'application/json' };

  static async with(points: number): Promise<Account> {
    const account = new Account();
    if (points) await account.post('/v1/dev/grant', { points });
    return account;
  }
  /** What the server says it has, in points. */
  async points(): Promise<number> {
    return (await this.send('GET', '/v1/account')).body.points;
  }
  /** What the database has it at, in micro-dollars, holds left out. */
  get micros(): number | undefined {
    return rows('SELECT balance FROM accounts WHERE id = ?', this.id)[0]?.balance;
  }
  get ledger(): any[] {
    return rows('SELECT * FROM ledger WHERE account = ? ORDER BY id', this.id);
  }
  get holds(): any[] {
    return rows('SELECT * FROM holds WHERE account = ?', this.id);
  }
  /** What the last thing it asked for cost, in micro-dollars. */
  get lastCost(): number {
    return -this.ledger.at(-1)?.change;
  }
  post(path: string, body: unknown, signal?: AbortSignal) {
    return this.send('POST', path, body, signal);
  }
  async send(method: string, path: string, body?: unknown, signal?: AbortSignal) {
    const response = await this.open(method, path, body, signal);
    const text = await response.text();
    let parsed: any;
    try {
      parsed = JSON.parse(text);
    } catch {
      parsed = text;
    }
    return { status: response.status, headers: response.headers, body: parsed, code: parsed?.error?.code as string | undefined };
  }
  /** The answer as it comes in, for a stream. */
  open(method: string, path: string, body?: unknown, signal?: AbortSignal): Promise<Response> {
    return fetch(base + path, { method, headers: this.headers, body: body === undefined ? undefined : JSON.stringify(body), signal });
  }
}

/** An event stream's events. */
export const events = (text: string): any[] =>
  text.split('\n').filter((line) => line.startsWith('data:')).map((line) => JSON.parse(line.slice(5)));

/** `payload` signed as the App Store signs, or by another of run.sh's certificates. */
export async function sign(payload: object, by: 'appStore' | 'plain' | 'forged' | 'xcode' = 'appStore'): Promise<string> {
  const { chain, key } = certificates[by];
  const part = (value: object) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const body = `${part({ alg: 'ES256', x5c: chain })}.${part(payload)}`;
  const secret = await crypto.subtle.importKey('jwk', key, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, secret, new TextEncoder().encode(body));
  return `${body}.${Buffer.from(signature).toString('base64url')}`;
}

let made = 0;
/** A number of the App Store's, not used before. */
export const number = () => String(2_000_000_000_000 + Math.floor(Math.random() * 1e9) * 1_000 + made++);

/** A pack bought, as the App Store tells it. */
export const bought = (account: Account, pack: number, more: object = {}) => ({
  transactionId: number(), productId: `com.chenye.cue.points.${pack}`, bundleId: 'com.chenye.cue', appAccountToken: account.id,
  environment: 'Production', type: 'Consumable', signedDate: Date.now(), appTransactionId: number(), ...more,
});
/** The app's install, as the App Store tells it. */
export const installed = (more: object = {}) => ({
  receiptType: 'Production', bundleId: 'com.chenye.cue', appTransactionId: number(), signedDate: Date.now(), ...more,
});
