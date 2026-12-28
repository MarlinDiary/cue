import { type Account, accountID, authenticate, forget, join } from './account';
import { type Env, HttpError, json, readJSON } from './env';
import { settleLost } from './ledger';
import * as routes from './routes';

/** Where a request comes from: one home or phone has every address of its IPv6 network, so the network stands for it. */
function address(request: Request): string {
  const ip = request.headers.get('CF-Connecting-IP') ?? '';
  if (!ip.includes(':')) return ip;
  const [front, back] = ip.split('::').map((part) => part.split(':').filter(Boolean));
  const gap = back ? Array(8 - front.length - back.length).fill('0') : [];
  return [...front, ...gap, ...(back ?? [])].slice(0, 4).join(':');
}

/** Refuses what comes too often from one `key` (wrangler.toml has how often that is). */
async function limit(limiter: RateLimit, key: string): Promise<void> {
  const { success } = await limiter.limit({ key });
  if (!success) throw new HttpError(429, 'rate_limit_exceeded', 'Too many requests at once. Try again in a minute.');
}

async function answer(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  try {
    const { pathname } = new URL(request.url);
    const route = `${request.method} ${pathname}`;
    await limit(env.ADDRESS_LIMIT, address(request));
    if (route === 'POST /v1/apple/notifications') return await routes.appleNotification(request, env);
    if (route === 'POST /v1/report') {
      // The account only counts how many it sends, here and nowhere else: a report says nothing of who made it.
      await limit(env.REPORT_LIMIT, accountID(request) ?? address(request));
      return await routes.report(request, env);
    }
    const account = await authenticate(request, env);
    // What the app asks often, for next to nothing, never stands in the way of what the user asks.
    const isSmall = ['/v1/decide', '/v1/count', '/v1/speech'].includes(pathname);
    await limit(isSmall ? env.SMALL_LIMIT : env.ACCOUNT_LIMIT, account.id);
    return await routed(route, request, env, ctx, account);
  } catch (error) {
    if (error instanceof HttpError) return error.response();
    if (error instanceof SyntaxError) return json({ error: { code: 'bad_request', message: 'Not JSON.' } }, 400);
    console.error(error);
    return json({ error: { code: 'server_error', message: 'Something went wrong on Cue’s server.' } }, 500);
  }
}

async function routed(route: string, request: Request, env: Env, ctx: ExecutionContext, account: Account): Promise<Response> {
  switch (route) {
    case 'GET /v1/account': return routes.account(env, account);
    case 'DELETE /v1/account':
      await forget(env, account);
      return json({ ok: true });
    case 'POST /v1/account/join':
      await join(env, account, (await readJSON(request, 1_024)).other);
      return json({ ok: true });
    case 'POST /v1/entry': return routes.entry(request, env, ctx, account);
    case 'POST /v1/picture': return routes.picture(request, env, ctx, account);
    case 'POST /v1/brief': return routes.brief(request, env, account);
    case 'POST /v1/chat': return routes.chat(request, env, ctx, account);
    case 'POST /v1/speech': return routes.speech(request, env, ctx, account);
    case 'POST /v1/transcribe': return routes.transcribe(request, env, account);
    case 'POST /v1/decide': return routes.decide(request, env, account);
    case 'POST /v1/offer': return routes.offer(request, env, account);
    case 'POST /v1/note': return routes.note(request, env, account);
    case 'POST /v1/split': return routes.split(request, env, account);
    case 'POST /v1/count': return routes.count(request, env, account);
    case 'POST /v1/purchase': return routes.purchase(request, env, account);
    // The versions in TestFlight before 2026-12-25 ask for them by the second name.
    case 'POST /v1/free-points':
    case 'POST /v1/test-points': return routes.freePoints(request, env, account);
    case 'POST /v1/dev/grant': return routes.grant(request, env, account);
    default: throw new HttpError(404, 'not_found', 'Not found.');
  }
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const work = answer(request, env, ctx);
    // What was asked of OpenAI is paid for, so it is seen through, and kept, even when the app has gone.
    ctx.waitUntil(work);
    return work;
  },

  /** Every quarter of an hour (wrangler.toml): settles what was never settled, and drops old reports. */
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    await settleLost(env);
    await routes.forgetReports(env);
  },
} satisfies ExportedHandler<Env>;
