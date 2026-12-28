import { type Env, HttpError, sha256Hex } from './env';

export interface Account {
  id: string;
  /** What its secret comes to, kept with the account once it is opened (`ledger.ts › credit`). */
  tokenHash: string;
  /** Its points in micro-dollars, those held for requests under way included. */
  balance: number;
}

const AUTHORIZATION = /^Bearer ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.([A-Za-z0-9_-]{32,128})$/;

/** What a request or another account of the user's (`join`) gives as `Authorization`, apart. */
async function read(authorization: unknown): Promise<{ id: string; tokenHash: string } | null> {
  const match = AUTHORIZATION.exec(typeof authorization === 'string' ? authorization : '');
  return match && { id: match[1], tokenHash: await sha256Hex(match[2]) };
}

/** The account a request says it is for, not yet known to be its own. */
export function accountID(request: Request): string | undefined {
  return AUTHORIZATION.exec(request.headers.get('Authorization') ?? '')?.[1];
}

/**
 * The account a request is for. The app makes up its account, an id and a secret kept in the user's iCloud Keychain:
 * there is nothing to sign up for. The server keeps one only once it has been given points, so an account the user
 * deleted isn't opened again by a request still on its way, and one never given any is nothing but a balance of none.
 */
export async function authenticate(request: Request, env: Env): Promise<Account> {
  const said = await read(request.headers.get('Authorization'));
  if (!said) throw new HttpError(401, 'unauthorized', 'The request had no account.');
  const { id, tokenHash } = said;
  const row = await env.DB.prepare(`SELECT token_hash, balance + (SELECT coalesce(sum(amount), 0) FROM holds
    WHERE account = ?1) AS balance FROM accounts WHERE id = ?1`).bind(id)
    .first<{ token_hash: string; balance: number }>();
  if (row && row.token_hash !== tokenHash) throw new HttpError(401, 'unauthorized', 'The account’s secret didn’t match.');
  return { id, tokenHash, balance: row?.balance ?? 0 };
}

/** Whether the server keeps an account of that id. */
export async function isOpen(env: Env, id: string): Promise<boolean> {
  return await env.DB.prepare('SELECT 1 FROM accounts WHERE id = ?1').bind(id).first() !== null;
}

/**
 * Puts another account of the user's into this one, with all it has: two of their devices, each asked to use AI before
 * iCloud Keychain had brought it the other's account, make one each. `other` is that one's `Authorization`, which only
 * its owner has. One the server doesn't know, or that is in already, adds nothing.
 */
export async function join(env: Env, account: Account, other: unknown): Promise<void> {
  const said = await read(other);
  if (!said || said.id === account.id) throw new HttpError(400, 'bad_request', 'Not another account.');
  // Only while its secret is the one given, and all of it at once, so that nothing is added twice or lost on the way.
  const known = `EXISTS (SELECT 1 FROM accounts WHERE id = ?2 AND token_hash = ?3)`;
  const moved = (table: string) =>
    env.DB.prepare(`UPDATE ${table} SET account = ?1 WHERE account = ?2 AND ${known}`).bind(account.id, said.id, said.tokenHash);
  await env.DB.batch([
    env.DB.prepare(`INSERT INTO accounts (id, token_hash, balance, created_at)
      SELECT ?1, ?4, balance, ?5 FROM accounts WHERE id = ?2 AND token_hash = ?3
      ON CONFLICT (id) DO UPDATE SET balance = balance + excluded.balance`)
      .bind(account.id, said.id, said.tokenHash, account.tokenHash, Date.now()),
    moved('holds'),
    moved('ledger'),
    moved('purchases'),
    env.DB.prepare('DELETE FROM accounts WHERE id = ?1 AND token_hash = ?2').bind(said.id, said.tokenHash),
  ]);
}

/**
 * Deletes the account, with its balance and everything recorded about it. What was bought or given keeps only the App
 * Store's number for it, the product and the date, no longer whose it was, so that none of it is credited twice.
 */
export async function forget(env: Env, account: Account): Promise<void> {
  await env.DB.batch([
    env.DB.prepare('DELETE FROM holds WHERE account = ?1').bind(account.id),
    env.DB.prepare('DELETE FROM ledger WHERE account = ?1').bind(account.id),
    env.DB.prepare(`UPDATE purchases SET account = '' WHERE account = ?1`).bind(account.id),
    env.DB.prepare('DELETE FROM accounts WHERE id = ?1').bind(account.id),
  ]);
}
