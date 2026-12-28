import { type Account, isOpen } from './account';
import { SignatureError, verifySigned } from './apple';
import { isHeard, secondsOf } from './audio';
import { base64ToBytes, type Env, HttpError, json, readJSON, sha256Hex } from './env';
import { claim, credit, type Estimate, type Hold, LIBRARY_HIT, type Limit, paid, POINT, points, settle, takeBack } from './ledger';
import { counted, found, keepPicture, lookup, pictureFor, remember, withhold } from './library';
import { imageCost, MODELS, openai, openaiForm, PICTURE_COST, refusal, textCost, textEstimate, tokens, transcribeCost, type Usage } from './openai';
import { prompts } from './prompts';
import { readAloud, readingEstimate, readingNames } from './reading';
import { eventStream, relay } from './sse';

/** The packs the app sells, and the points each gives. */
export const PRODUCTS: Record<string, number> = {
  'com.chenye.cue.points.20': 20,
  'com.chenye.cue.points.48': 48,
  'com.chenye.cue.points.120': 120,
  'com.chenye.cue.points.240': 240,
};

/** The points a new install gets, once for each Apple Account: enough to see what AI does for a few words. */
const FREE_POINTS = 5;
/** What new installs get in a day, in all: 200 of them. */
const FREE_LIMIT: Limit = { where: `product = 'free'`, points: 200 * FREE_POINTS };

/**
 * The points an install TestFlight made gets. Each point is OpenAI cost paid for real, so a public TestFlight link gives
 * each tester 50 (user, 2026-11-01: "每人 50 点", the link held to 100 testers).
 */
const TEST_POINTS = 50;

/**
 * Packs that cost nothing, bought in TestFlight and by App Review, both of them Apple's sandbox: they give what they say,
 * since a reviewer must see a pack arrive, also when the next version is reviewed. So they are held to what a day may
 * give away, about one of each pack to an account or a download, and twice that to everyone.
 */
const TRIALS = `environment != 'Production' AND product LIKE 'com.chenye.cue.points.%'`;
const TRIAL_LIMITS: Limit[] = [
  { where: `${TRIALS} AND (account = ?2 OR install = ?7)`, points: 500 },
  { where: TRIALS, points: 1_000 },
];

/**
 * A new word: the account must have enough for its picture too, so a word isn't left without one, and the app asks for 1.5
 * points before it sends one. The entry itself comes to a third of a point, or 1.3 at the very most (`ENTRY_TOKENS`), and
 * holds less than that, so that several words can be added at once.
 */
const ENTRY: Estimate = { needs: 1.4 * POINT, most: 20_000, least: 4_400 };
const PICTURE: Estimate = { needs: 20_000, most: 20_000, least: PICTURE_COST };

/** The most an answer may come to, in tokens, what the model thinks included: several times what one usually does. */
const ENTRY_TOKENS = 3_000;
const BRIEF_TOKENS = 1_500;
const CHAT_TOKENS = { usual: 500, least: 1_500, most: 6_000 };
const NOTE_TOKENS = 2_000;

/** The most a request may send, in bytes. */
const KB = 1_024;
const MB = 1_024 * KB;

const badRequest = (message: string) => new HttpError(400, 'bad_request', message);

function pointsHeader(balance: number): Record<string, string> {
  return { 'X-Cue-Points': String(points(balance)) };
}

function text(value: unknown, name: string, max: number): string {
  if (typeof value !== 'string' || !value.trim() || value.length > max) throw badRequest(`${name} is missing or too long.`);
  return value;
}

/** An answer passed on as OpenAI gave it, an error too, so the app reads it as it reads OpenAI's own. */
function passedOn(status: number, body: string, balance: number): Response {
  return new Response(body, { status, headers: { 'Content-Type': 'application/json', ...pointsHeader(balance) } });
}

/** What a request that may cost up to `most`, all of it known beforehand, holds. */
const exactly = (most: number): Estimate => ({ needs: most, most, least: most });

function usageOf(answer: string): Usage | undefined {
  try {
    return JSON.parse(answer)?.usage;
  } catch {
    return undefined;
  }
}

/** Asks OpenAI for something it answers whole, passed on as it came, at `cost` of what it says it used. */
async function whole(env: Env, account: Account, kind: string, path: string, body: object, estimate: Estimate,
  cost: (usage: Usage) => number): Promise<Response> {
  return paid(env, account, kind, estimate, async (hold) => {
    const upstream = await openai(env, path, body);
    if (!upstream.ok) return refused(env, hold, upstream);
    const answer = await upstream.text();
    const usage = usageOf(answer);
    return passedOn(upstream.status, answer, await settle(env, hold, usage ? cost(usage) : estimate.least));
  });
}

/** What OpenAI refused to start, told to the app: nobody pays for it, but for what it had done before (`cost`). */
async function refused(env: Env, hold: Hold, upstream: Response, cost = 0): Promise<Response> {
  const told = refusal(upstream.status, await upstream.text());
  return passedOn(told.status, told.body, await settle(env, hold, cost, 'failed'));
}

/** What is left of an account's test points, which the versions in TestFlight before 2026-12-25 ask for. */
async function testPoints(env: Env, account: string): Promise<{ limit: number; left: number }> {
  const given = await env.DB.prepare(`SELECT 1 FROM purchases WHERE account = ?1 AND product = 'testflight'`)
    .bind(account).first();
  return { limit: TEST_POINTS, left: given ? 0 : TEST_POINTS };
}

export async function account(env: Env, account: Account): Promise<Response> {
  return json({ points: points(account.balance), testPoints: await testPoints(env, account.id) }, 200,
    pointsHeader(account.balance));
}

/** The library's entry for a word, all at once. */
const shared = (entry: string, balance: number) => [
  { type: 'cue.entry', shared: true },
  { type: 'response.output_text.delta', delta: entry },
  { type: 'cue.points', points: points(balance) },
  { type: 'response.completed', response: { status: 'completed' } },
];

/** What an entry stopped early has cost: what was written so far, and the instructions read. */
const begun = (written: string) => ENTRY.least + Math.ceil((written.length / 3) * 10);

/**
 * A word's entry, streamed as OpenAI streams it. A word someone has added before comes whole from the library, for
 * 0.2 points: at once when it was typed as itself, and as soon as the model has told which word it is when it was asked
 * for in Chinese, by a question or misspelt. `fresh` (an entry written again on purpose) is always a new one.
 */
export async function entry(request: Request, env: Env, ctx: ExecutionContext, account: Account): Promise<Response> {
  const body = await readJSON(request, 8 * KB);
  const input = text(body.input, 'input', 400);
  const fresh = body.fresh === true;
  const hit = fresh ? null : await lookup(env, input);
  if (hit) {
    const balance = await paid(env, account, 'library', exactly(LIBRARY_HIT),
      (hold) => settle(env, hold, LIBRARY_HIT, undefined, 0));
    ctx.waitUntil(counted(env, hit.key));
    return eventStream(shared(hit.entry, balance));
  }
  return paid(env, account, 'entry', ENTRY, async (hold) => {
    const upstream = await openai(env, 'responses', {
      model: MODELS.entry,
      reasoning: { effort: 'low' },
      store: false,
      stream: true,
      max_output_tokens: ENTRY_TOKENS,
      instructions: prompts.entryInstructions,
      input,
      text: { format: { type: 'json_schema', name: 'word_entry', strict: true, schema: prompts.entrySchema } },
    });
    if (!upstream.ok) return refused(env, hold, upstream);
    return relay(request, upstream, ctx, {
      head: [{ type: 'cue.entry', shared: false }],
      instead: fresh ? undefined : async (written) => {
        const hit = await found(env, input, written);
        if (!hit) return hit;
        const balance = await settle(env, hold, LIBRARY_HIT, 'library', begun(written));
        ctx.waitUntil(counted(env, hit.key));
        return shared(hit.entry, balance);
      },
      async end(written, usage) {
        const balance = await settle(env, hold, textCost(MODELS.entry, usage));
        if (!fresh) ctx.waitUntil(remember(env, input, written));
        return [{ type: 'cue.points', points: points(balance) }];
      },
      async abort(written, usage) {
        // The wall found the card it already had.
        await settle(env, hold, usage ? textCost(MODELS.entry, usage) : begun(written), 'stopped');
      },
    });
  });
}

/**
 * A picture for a brief: the library's, when the brief is a library entry's and its picture is drawn, at no cost.
 * `fresh` (one drawn again on purpose) always draws.
 */
export async function picture(request: Request, env: Env, ctx: ExecutionContext, account: Account): Promise<Response> {
  const body = await readJSON(request, 8 * KB);
  const idea = text(body.idea, 'idea', 800);
  const fresh = body.fresh === true;
  const shared = fresh ? null : await pictureFor(env, idea);
  if (shared) {
    return new Response(shared.body, {
      headers: { 'Content-Type': 'image/png', 'X-Cue-Shared': '1', ...pointsHeader(account.balance) },
    });
  }
  return paid(env, account, 'picture', PICTURE, async (hold) => {
    const upstream = await openai(env, 'images/generations', {
      model: MODELS.picture,
      prompt: `${prompts.pictureStyle} Subject: ${idea.endsWith('.') ? idea.slice(0, -1) : idea}.`,
      size: '1024x1024',
      quality: 'medium',
      background: 'transparent',
      output_format: 'png',
    });
    const answer = await upstream.text();
    let parsed: any;
    try {
      parsed = JSON.parse(answer);
    } catch {
      parsed = undefined;
    }
    if (!upstream.ok) {
      // One the safety system turned down was drawn before it was judged.
      const cost = parsed?.error?.code === 'moderation_blocked' ? PICTURE_COST : 0;
      const told = refusal(upstream.status, answer);
      return passedOn(told.status, told.body, await settle(env, hold, cost, 'refused'));
    }
    const base64 = parsed?.data?.[0]?.b64_json;
    if (typeof base64 !== 'string') {
      return passedOn(502, JSON.stringify({ error: { message: 'The image service returned an empty picture.' } }),
        await settle(env, hold, 0, 'empty'));
    }
    const png = base64ToBytes(base64);
    const balance = await settle(env, hold, imageCost(parsed.usage));
    if (!fresh) ctx.waitUntil(keepPicture(env, idea, png));
    return new Response(png, { headers: { 'Content-Type': 'image/png', ...pointsHeader(balance) } });
  });
}

/** A new brief for a picture the safety system turned down, answered as OpenAI answers. */
export async function brief(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 32 * KB);
  const idea = text(body.idea, 'idea', 800);
  const headword = text(body.headword, 'headword', 400);
  const refusal = text(body.refusal, 'refusal', 4_000);
  const meaning = typeof body.meaning === 'string' && body.meaning ? ` (${body.meaning.slice(0, 400)})` : '';
  const input = `Word: ${headword}${meaning}\nBrief: ${idea}\nSafety system: ${refusal}`;
  const sent = tokens(prompts.saferBriefInstructions + input);
  return whole(env, account, 'brief', 'responses', {
    model: MODELS.brief,
    reasoning: { effort: 'low' },
    store: false,
    max_output_tokens: BRIEF_TOKENS,
    instructions: prompts.saferBriefInstructions,
    input,
    text: { format: { type: 'json_schema', name: 'picture_brief', strict: true, schema: {
      type: 'object', additionalProperties: false, required: ['brief'], properties: { brief: { type: 'string' } },
    } } },
  }, textEstimate(MODELS.brief, sent, 300, BRIEF_TOKENS), (usage) => textCost(MODELS.brief, usage));
}

/**
 * An answer in a conversation, streamed as OpenAI streams it. The app sends what the conversation is about. In the wall's
 * conversation AI can hand over a deck of the wall's cards (`show_deck`); the decks it handed over come back with the
 * conversation as the calls it made.
 *
 * What it holds goes by what is sent, the wall's lines above all: a few hundred words come to over half a point before
 * anything is answered.
 */
export async function chat(request: Request, env: Env, ctx: ExecutionContext, account: Account): Promise<Response> {
  const body = await readJSON(request, MB);
  const kind = body.kind === 'wall' ? 'wall' : body.kind === 'word' ? 'word' : null;
  if (!kind || !Array.isArray(body.lines) || body.lines.length > 5_000 || !Array.isArray(body.messages)
    || body.messages.length === 0 || body.messages.length > 180) {
    throw badRequest('The conversation is missing or too long.');
  }
  const lines = body.lines.map((line: unknown) => text(line, 'line', 4_000));
  const messages = body.messages.map((message: any) => {
    if (message?.type === 'function_call' && message.name === 'show_deck') {
      return { type: 'function_call', call_id: text(message.call_id, 'call', 200), name: 'show_deck',
        arguments: text(message.arguments, 'arguments', 20_000) };
    }
    if (message?.type === 'function_call_output') {
      return { type: 'function_call_output', call_id: text(message.call_id, 'call', 200),
        output: text(message.output, 'output', 400) };
    }
    if (message?.role !== 'user' && message?.role !== 'assistant') throw badRequest('Unknown role.');
    return { role: message.role, content: text(message.content, 'message', 12_000) };
  });
  const instructions = prompts.chat(kind, lines);
  const tools = kind === 'wall' ? { tools: [prompts.deckTool], parallel_tool_calls: false } : {};
  const sent = tokens(instructions + JSON.stringify(tools) + JSON.stringify(messages));
  const estimate = textEstimate(MODELS.chat, sent, CHAT_TOKENS.usual, CHAT_TOKENS.most);
  return paid(env, account, 'chat', estimate, async (hold) => {
    // As long an answer as there are points for, but never one that stops short of saying anything.
    const affordable = Math.floor(CHAT_TOKENS.most * (hold.amount - estimate.least) / (estimate.most - estimate.least));
    const upstream = await openai(env, 'responses', {
      model: MODELS.chat,
      reasoning: { effort: 'low' },
      store: false,
      stream: true,
      max_output_tokens: Math.max(affordable, CHAT_TOKENS.least),
      instructions,
      input: messages,
      ...tools,
    });
    if (!upstream.ok) return refused(env, hold, upstream);
    return relay(request, upstream, ctx, {
      async end(_written, usage) {
        return [{ type: 'cue.points', points: points(await settle(env, hold, textCost(MODELS.chat, usage), kind)) }];
      },
      async abort(written, usage) {
        // Stopped early: everything that was sent, and what was written so far.
        const cost = textCost(MODELS.chat, usage ?? { input_tokens: sent, output_tokens: tokens(written) });
        await settle(env, hold, cost, 'stopped');
      },
    });
  });
}

/** A text read aloud, kept for everyone: a word anyone has heard plays for the next one at no cost. */
export async function speech(request: Request, env: Env, ctx: ExecutionContext, account: Account): Promise<Response> {
  const body = await readJSON(request, 8 * KB);
  const input = text(body.text, 'text', 1_000);
  const voice = (audio: Uint8Array, balance: number) =>
    new Response(audio, { headers: { 'Content-Type': 'audio/mpeg', ...pointsHeader(balance) } });
  const names = await readingNames(input);
  for (const name of names) {
    const kept = await env.LIBRARY.get(name);
    const audio = kept && new Uint8Array(await kept.arrayBuffer());
    // Some were kept with nothing in them, before that was looked for.
    if (audio && isHeard(audio)) return voice(audio, account.balance);
  }
  return paid(env, account, 'speech', readingEstimate(input), async (hold) => {
    const { audio, refusal, cost } = await readAloud(env, input);
    if (refusal) return refused(env, hold, refusal, cost);
    if (!audio) {
      return passedOn(502, JSON.stringify({ error: { code: 'not_read', message: 'AI couldn’t read this aloud.' } }),
        await settle(env, hold, cost, 'unread'));
    }
    const balance = await settle(env, hold, cost);
    ctx.waitUntil(env.LIBRARY.put(names[names.length - 1], audio, { httpMetadata: { contentType: 'audio/mpeg' } }));
    return voice(audio, balance);
  });
}

/** The longest recording written out, in seconds: the app stops at a minute. */
const LONGEST_RECORDING = 64;

/**
 * What was said, written out: the app sends its recording (AAC, at most a minute), and the answer is OpenAI's, which the
 * app reads as it reads its own key's. Charged by the length of the speech, which OpenAI tells, or else the recording.
 */
export async function transcribe(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 600 * KB);
  const audio = base64ToBytes(text(body.audio, 'audio', 600 * KB));
  const length = secondsOf(audio);
  if (length === null || length > LONGEST_RECORDING) throw badRequest('The recording is too long, or not one of the app’s.');
  return paid(env, account, 'transcribe', exactly(transcribeCost(length)), async (hold) => {
    const form = new FormData();
    form.append('model', MODELS.transcribe);
    form.append('file', new Blob([audio], { type: 'audio/mp4' }), 'speech.m4a');
    form.append('prompt', prompts.transcribePrompt);
    form.append('languages[]', 'zh');
    form.append('languages[]', 'en');
    const upstream = await openaiForm(env, 'audio/transcriptions', form);
    if (!upstream.ok) return refused(env, hold, upstream);
    const reply = await upstream.text();
    const used: any = usageOf(reply);
    const seconds = used?.type === 'duration' && Number(used.seconds) > 0 ? Number(used.seconds) : length;
    return passedOn(upstream.status, reply, await settle(env, hold, transcribeCost(seconds)));
  });
}

/** Whether what is being typed is a card the wall already has, answered as OpenAI's Decisions API answers. */
export async function decide(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, MB);
  const input = text(body.input, 'input', 400);
  if (!Array.isArray(body.choices) || body.choices.length === 0 || body.choices.length > 5_000) {
    throw badRequest('The choices are missing or too many.');
  }
  const choices = body.choices.map((choice: any) => ({
    value: text(choice?.value, 'choice', 400),
    description: text(choice?.description ?? '-', 'description', 1_000),
  }));
  return decision(env, account, 'decide', input, 'card', prompts.decideInstructions, choices);
}

/** Whether one line typed into the wall's field asks for one card or several, answered as the Decisions API answers. */
export async function count(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 16 * KB);
  const input = text(body.input, 'input', 4_000);
  return decision(env, account, 'count', input, 'count', prompts.countInstructions, prompts.countChoices);
}

/** One of OpenAI's decisions, of which only what is sent is billed. */
function decision(env: Env, account: Account, kind: string, input: string, name: string, instructions: string,
  choices: unknown): Promise<Response> {
  const sent = tokens(input + instructions + JSON.stringify(choices));
  return whole(env, account, kind, 'decisions', {
    model: MODELS.decide, input, questions: [{ type: 'choice', name, instructions, choices }],
  }, textEstimate(MODELS.decide, sent, 0, 0), (usage) => textCost(MODELS.decide, { input_tokens: usage.input_tokens }));
}

/** The words an answer just written offers to keep on the wall, answered as OpenAI answers. */
export async function offer(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, MB);
  const question = text(body.question, 'question', 12_000);
  const answer = text(body.answer, 'answer', 24_000);
  if (!Array.isArray(body.saved) || body.saved.length > 5_000) throw badRequest('The saved words are missing or too many.');
  const saved = body.saved.map((word: unknown) => text(word, 'saved word', 400));
  return judged(env, account, 'offer', prompts.offer(saved), `Question:\n${question}\n\nAnswer:\n${answer}`, 'offers',
    prompts.offerSchema);
}

/** What of an exchange in a word's conversation is worth keeping on its card, answered as OpenAI answers. */
export async function note(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 128 * KB);
  const headword = text(body.headword, 'headword', 400);
  const question = text(body.question, 'question', 12_000);
  const answer = text(body.answer, 'answer', 24_000);
  return judged(env, account, 'note', prompts.note(headword), `Question:\n${question}\n\nAnswer:\n${answer}`, 'note',
    prompts.noteSchema);
}

/** The separate things one line typed into the wall's field asks a card for, answered as OpenAI answers. */
export async function split(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 16 * KB);
  const input = text(body.text, 'text', 4_000);
  // They are the line itself again, each with its own quotation marks.
  return judged(env, account, 'split', prompts.splitInstructions, input, 'split', prompts.splitSchema,
    NOTE_TOKENS + 2 * tokens(input));
}

/** One of the small questions the app asks about a text, answered whole in the shape of `schema`. */
function judged(env: Env, account: Account, kind: 'offer' | 'note' | 'split', instructions: string, input: string,
  name: string, schema: unknown, most = NOTE_TOKENS): Promise<Response> {
  return whole(env, account, kind, 'responses', {
    model: MODELS[kind],
    reasoning: { effort: 'low' },
    store: false,
    max_output_tokens: most,
    instructions,
    input,
    text: { format: { type: 'json_schema', name, strict: true, schema } },
  }, textEstimate(MODELS[kind], tokens(instructions + input), 200, most), (usage) => textCost(MODELS[kind], usage));
}

/** What the App Store signed, once its signature is checked. Anything else is refused as `code`. */
async function signed(env: Env, jws: string, code: string): Promise<any> {
  const isLocal = env.ALLOW_XCODE_TRANSACTIONS === '1';
  try {
    return await verifySigned(jws, { allowXcode: isLocal, root: isLocal ? env.TEST_ROOT : undefined });
  } catch (error) {
    if (error instanceof SignatureError) throw new HttpError(400, code, error.message);
    throw error;
  }
}

/**
 * A purchase made in the app, credited once: the app sends the transaction the App Store signed. One that cost nothing
 * (TestFlight's, App Review's, Xcode's) comes out of what a day may give away (`TRIAL_LIMITS`); beyond it, the app keeps
 * the transaction and sends it again.
 */
export async function purchase(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 32 * KB);
  const transaction = await signed(env, text(body.transaction, 'transaction', 20_000), 'bad_transaction');
  const pack = PRODUCTS[transaction.productId];
  if (transaction.bundleId !== env.BUNDLE_ID || !pack) throw new HttpError(400, 'bad_transaction', 'Unknown product.');
  // Bought for an account deleted before it came, as one a parent approved later, it goes to the one there is now.
  const buyer = String(transaction.appAccountToken ?? '').toLowerCase();
  if (!buyer || (buyer !== account.id && await isOpen(env, buyer))) {
    throw new HttpError(400, 'bad_transaction', 'The purchase was made for another account.');
  }
  if (transaction.revocationDate) throw new HttpError(400, 'bad_transaction', 'The purchase was refunded.');
  const isPaid = transaction.environment === 'Production';
  // Xcode has 0 for every download.
  const install = !isPaid && transaction.appTransactionId > 0 ? String(transaction.appTransactionId) : undefined;
  const given = await claim(env, account, {
    id: String(transaction.transactionId), kind: 'purchase', product: transaction.productId, points: pack,
    environment: String(transaction.environment), install, limits: isPaid ? [] : TRIAL_LIMITS,
  });
  if (!given) throw new HttpError(429, 'given_out', 'Today’s test points are all given out. This pack’s will come tomorrow.');
  return json({ points: points(given.balance), credited: given.credited, testPoints: await testPoints(env, account.id) },
    200, pointsHeader(given.balance));
}

/**
 * The points a new install gets, with nothing to buy: the app sends the record of its install the App Store signed, and
 * each Apple Account gets them once, however many accounts it makes here. An install TestFlight made gets more (user,
 * 2026-11-01: "能不能发一个…不带付费的？…以后再弄").
 */
export async function freePoints(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJSON(request, 32 * KB);
  const install = await signed(env, text(body.appTransaction, 'appTransaction', 20_000), 'bad_install');
  if (install.bundleId !== env.BUNDLE_ID || !install.appTransactionId) {
    throw new HttpError(400, 'bad_install', 'Not this app’s install.');
  }
  const isSold = install.receiptType === 'Production';
  const kind = isSold ? 'free' : 'testflight';
  const given = await claim(env, account, {
    id: `install-${install.appTransactionId}`, kind, product: kind, points: isSold ? FREE_POINTS : TEST_POINTS,
    environment: String(install.receiptType), limits: isSold ? [FREE_LIMIT] : [],
  });
  if (!given) throw new HttpError(429, 'given_out', 'Today’s free points are all given out. Try again tomorrow.');
  return json({ points: points(given.balance), credited: given.credited, testPoints: await testPoints(env, account.id) },
    200, pointsHeader(given.balance));
}

/**
 * What the App Store tells about purchases after the fact (App Store Server Notifications V2): a refunded pack takes
 * its points back, down below zero if they were spent.
 */
export async function appleNotification(request: Request, env: Env): Promise<Response> {
  const body = await readJSON(request, 64 * KB);
  const notification = await signed(env, text(body.signedPayload, 'signedPayload', 50_000), 'bad_notification');
  if ((notification.notificationType === 'REFUND' || notification.notificationType === 'REVOKE')
    && notification.data?.signedTransactionInfo) {
    const transaction = await signed(env, notification.data.signedTransactionInfo, 'bad_notification');
    await takeBack(env, String(transaction.transactionId), String(transaction.productId), String(transaction.environment));
  }
  return json({ ok: true });
}

/**
 * How many reports are taken in a day, in all, for how many days they are kept, and how many of them at once: one is up
 * to a quarter of a megabyte, and the database, which has everyone's points in it too, must never be filled with them.
 */
const REPORTS_A_DAY = 200;
const REPORT_DAYS = 90;
const REPORTS = 1_000;

const day = (time: number) => new Date(time).toISOString().slice(0, 10);

/**
 * Something AI wrote or drew that the user says is wrong or offensive, kept to be looked at (README, Reports): what it
 * is, what they add to it, and the day. Not who: nothing in it leads back to an account. What the library has of it is
 * given to nobody else until then.
 */
export async function report(request: Request, env: Env): Promise<Response> {
  const body = await readJSON(request, 256 * KB);
  const kind = ['entry', 'picture', 'answer'].find((kind) => kind === body.kind);
  if (!kind) throw badRequest('Nothing to report.');
  const content = text(body.content, 'content', 240 * KB);
  const note = body.note ? text(body.note, 'note', 1_000) : null;
  const taken = await env.DB.prepare(`INSERT INTO reports (day, kind, content, note) SELECT ?1, ?2, ?3, ?4
    WHERE (SELECT count(*) FROM reports WHERE day = ?1) < ${REPORTS_A_DAY}
      AND (SELECT count(*) FROM reports) < ${REPORTS} RETURNING id`)
    .bind(day(Date.now()), kind, content, note).first<{ id: number }>();
  if (!taken) throw new HttpError(429, 'reports_full', 'Too many reports today. Try again tomorrow.');
  if (kind !== 'answer' && body.idea) {
    const key = await withhold(env, kind as 'entry' | 'picture', text(body.idea, 'idea', 800));
    if (key) await env.DB.prepare('UPDATE reports SET key = ?1 WHERE id = ?2').bind(key, taken.id).run();
  }
  return json({ ok: true });
}

/** Drops the reports kept long enough. */
export async function forgetReports(env: Env): Promise<void> {
  await env.DB.prepare('DELETE FROM reports WHERE day < ?1').bind(day(Date.now() - REPORT_DAYS * 86_400_000)).run();
}

/** Local development only: points given, to try the app without buying. */
export async function grant(request: Request, env: Env, account: Account): Promise<Response> {
  if (env.DEV_GRANTS !== '1') throw new HttpError(404, 'not_found', 'Not found.');
  const body = await readJSON(request, KB);
  const count = Number(body.points);
  if (!Number.isFinite(count) || Math.abs(count) > 10_000) throw badRequest('Bad points.');
  const balance = await credit(env, account, Math.round(count * POINT), 'grant', 'development');
  return json({ points: points(balance) }, 200, pointsHeader(balance));
}
