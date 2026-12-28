import type { Account } from './account';
import { type Env, HttpError } from './env';

/** Micro-dollars of OpenAI cost one point pays for: about one new word (entry and picture, measured 2026-10-10). */
export const POINT = 27_000;
/** A word someone has already added, from the shared library: 0.2 points, for the server and storage. */
export const LIBRARY_HIT = 5_400;

/** The points a balance comes to, to one decimal place, as the app shows them. */
export function points(micros: number): number {
  return Math.round((micros / POINT) * 10) / 10;
}

/** The least that must be shown as the balance for there to be `micros` in it, `points` having rounded it either way. */
function pointsFor(micros: number): number {
  return Math.ceil((micros / POINT) * 10 + 0.5) / 10;
}

/** What a request about to be made may cost, in micro-dollars. */
export interface Estimate {
  /** What the account must have for it to go ahead: about what one usually costs. */
  needs: number;
  /** All it may come to, held as far as the balance goes. */
  most: number;
  /** What it has cost from the moment OpenAI is asked, whatever becomes of the answer. */
  least: number;
}

/** What a request under way has taken from its account. */
export interface Hold {
  id: string;
  account: string;
  kind: string;
  amount: number;
}

/**
 * Takes what a request about to be made may cost, so two at once can't both spend the same points. Null when the account
 * hasn't enough for it.
 */
async function reserve(env: Env, account: string, kind: string, { needs, most, least }: Estimate): Promise<Hold | null> {
  const id = crypto.randomUUID();
  const [held] = await env.DB.batch<{ amount: number }>([
    env.DB.prepare(`INSERT INTO holds (id, account, kind, amount, least, created_at)
      SELECT ?1, id, ?3, min(?4, balance), ?5, ?6 FROM accounts WHERE id = ?2 AND balance >= ?7 RETURNING amount`)
      .bind(id, account, kind, most, least, Date.now(), needs),
    env.DB.prepare(`UPDATE accounts SET balance = balance - (SELECT amount FROM holds WHERE id = ?1)
      WHERE id = ?2 AND EXISTS (SELECT 1 FROM holds WHERE id = ?1)`).bind(id, account),
  ]);
  const amount = held.results[0]?.amount;
  return amount === undefined ? null : { id, account, kind, amount };
}

/**
 * Does `work` with what it may cost held, for `work` to settle. Whatever goes wrong before it has gives all of it back.
 */
export async function paid<Result>(env: Env, account: Account, kind: string, estimate: Estimate,
  work: (hold: Hold) => Promise<Result>): Promise<Result> {
  const hold = await reserve(env, account.id, kind, estimate);
  if (!hold) {
    // What is left and what this needs, for the app to ask for more points before it asks again.
    throw new HttpError(402, 'insufficient_points', 'Not enough points left.',
      { 'X-Cue-Points': String(points(account.balance)), 'X-Cue-Needs': String(pointsFor(estimate.needs)) });
  }
  try {
    return await work(hold);
  } catch (error) {
    await settle(env, hold, 0, 'failed');
    throw error;
  }
}

/** An account's points, those held for requests under way included: they are its own until they are spent. */
const balance = (env: Env, account: string) => env.DB.prepare(`SELECT balance + (SELECT coalesce(sum(amount), 0)
  FROM holds WHERE account = ?1) AS balance FROM accounts WHERE id = ?1`).bind(account);

/**
 * Settles a request, once: gives back what was held, takes `charge`, and records it with what OpenAI charged us, `cost`.
 * A hold already settled, or gone with its account, is left alone. Nothing the user typed or asked is recorded: only
 * what kind of request it was and what it cost. The balance can go a little below zero when a request cost more than was
 * held; the next purchase covers it. Returns the account's points.
 */
export async function settle(env: Env, hold: Hold, charge: number, detail?: string, cost = charge): Promise<number> {
  const results = await env.DB.batch<{ balance: number }>([
    // Whose it is now: the account may have been put into another meanwhile (`account.ts › join`).
    env.DB.prepare('UPDATE accounts SET balance = balance + ?2 WHERE id = (SELECT account FROM holds WHERE id = ?1)')
      .bind(hold.id, hold.amount - charge),
    env.DB.prepare(`INSERT INTO ledger (account, change, kind, cost, detail, created_at)
      SELECT account, ?2, kind, ?3, ?4, ?5 FROM holds WHERE id = ?1`)
      .bind(hold.id, -charge, cost, detail ?? null, Date.now()),
    env.DB.prepare('DELETE FROM holds WHERE id = ?1').bind(hold.id),
    balance(env, hold.account),
  ]);
  return results[3].results[0]?.balance ?? 0;
}

/** Adds to an account, opening it if these are its first points, and records it. */
export async function credit(env: Env, account: Account, amount: number, kind: string, detail: string): Promise<number> {
  const results = await env.DB.batch<{ balance: number }>([
    env.DB.prepare(`INSERT INTO accounts (id, token_hash, balance, created_at) VALUES (?1, ?2, ?3, ?4)
      ON CONFLICT (id) DO UPDATE SET balance = balance + excluded.balance`)
      .bind(account.id, account.tokenHash, amount, Date.now()),
    env.DB.prepare('INSERT INTO ledger (account, change, kind, cost, detail, created_at) VALUES (?1, ?2, ?3, 0, ?4, ?5)')
      .bind(account.id, amount, kind, detail, Date.now()),
    balance(env, account.id),
  ]);
  return results[2].results[0]?.balance ?? 0;
}

/** The most points given away in a day (UTC): `where` picks the purchases, in SQL, that count towards it. */
export interface Limit {
  where: string;
  points: number;
}

/** Something that gives an account points once: a purchase, or the points a new install gets. */
export interface Claim {
  /** The App Store's number for it. */
  id: string;
  kind: 'purchase' | 'free' | 'testflight';
  product: string;
  points: number;
  environment: string;
  /** The App Store's number for the download it was made in, noted for a purchase that cost nothing. */
  install?: string;
  /** For points nobody paid for. In their SQL, ?2 is the account and ?7 the download. */
  limits: Limit[];
}

/**
 * Credits what a claim gives, once: made again, when the answer to the first was lost, it gives nothing more and tells
 * what it gave, and another account gets nothing from it. Null when that would be more than may be given away today:
 * nothing is recorded, and it can be made again tomorrow.
 *
 * All in one step, so that neither two at once nor one broken off halfway credits it twice or not at all.
 */
export async function claim(env: Env, account: Account, claim: Claim): Promise<{ credited: number; balance: number } | null> {
  const now = Date.now();
  const today = new Date(now).setUTCHours(0, 0, 0, 0);
  const within = claim.limits.map(({ where, points }) => `AND ?4 + (SELECT coalesce(sum(points), 0) FROM purchases
    WHERE created_at >= ${today} AND ${where}) <= ${points}`).join(' ');
  // What it gives, until the ledger has it.
  const owed = `FROM purchases WHERE transaction_id = ?1 AND account = ?2 AND revoked = 0
    AND NOT EXISTS (SELECT 1 FROM ledger WHERE account = ?2 AND kind = ?3 AND detail = ?1)`;
  const results = await env.DB.batch<{ account: string; points: number; balance: number }>([
    env.DB.prepare(`INSERT OR IGNORE INTO purchases
      (transaction_id, account, product, points, environment, revoked, created_at, install)
      SELECT ?1, ?2, ?3, ?4, ?5, 0, ?6, ?7 WHERE true ${within}`)
      .bind(claim.id, account.id, claim.product, claim.points, claim.environment, now, claim.install ?? null),
    env.DB.prepare(`INSERT INTO accounts (id, token_hash, balance, created_at)
      SELECT ?2, ?4, points * ${POINT}, ?5 ${owed}
      ON CONFLICT (id) DO UPDATE SET balance = balance + excluded.balance`)
      .bind(claim.id, account.id, claim.kind, account.tokenHash, now),
    env.DB.prepare(`INSERT INTO ledger (account, change, kind, cost, detail, created_at)
      SELECT ?2, points * ${POINT}, ?3, 0, ?1, ?4 ${owed}`).bind(claim.id, account.id, claim.kind, now),
    env.DB.prepare('SELECT account, points FROM purchases WHERE transaction_id = ?1').bind(claim.id),
    balance(env, account.id),
  ]);
  const purchase = results[3].results[0];
  if (!purchase) return null;
  return { credited: purchase.account === account.id ? purchase.points : 0, balance: results[4].results[0]?.balance ?? 0 };
}

/**
 * Takes back what a purchase gave, once, as Apple refunds it: down below zero if it was spent. One the app hasn't sent
 * yet is noted as refunded, and gives nothing when it is.
 */
export async function takeBack(env: Env, id: string, product: string, environment: string): Promise<void> {
  const refunded = `FROM purchases JOIN accounts ON accounts.id = purchases.account
    WHERE transaction_id = ?1 AND revoked = 0`;
  await env.DB.batch([
    env.DB.prepare(`INSERT INTO ledger (account, change, kind, cost, detail, created_at)
      SELECT accounts.id, -points * ${POINT}, 'refund', 0, ?1, ?2 ${refunded}`).bind(id, Date.now()),
    env.DB.prepare(`UPDATE accounts SET balance = balance - (SELECT points * ${POINT} ${refunded})
      WHERE id = (SELECT accounts.id ${refunded})`).bind(id),
    env.DB.prepare(`INSERT INTO purchases (transaction_id, account, product, points, environment, revoked, created_at)
      VALUES (?1, '', ?2, 0, ?3, 1, ?4) ON CONFLICT (transaction_id) DO UPDATE SET revoked = 1`)
      .bind(id, product, environment, Date.now()),
  ]);
}

/** How long a request may be under way: a picture takes half a minute, and OpenAI gives none more than ten. */
const LOST = 15 * 60_000;

/**
 * Settles the requests nobody will: Cloudflare ends a Worker half a minute after the app has gone, whatever it still
 * waits for. OpenAI had been asked, so what that costs is taken and the rest comes back.
 */
export async function settleLost(env: Env): Promise<void> {
  const lost = await env.DB.prepare('SELECT id, account, kind, amount, least FROM holds WHERE created_at < ?1 LIMIT 40')
    .bind(Date.now() - LOST).all<Hold & { least: number }>();
  for (const hold of lost.results) await settle(env, hold, hold.least, 'lost');
}
