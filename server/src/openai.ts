import type { Env } from './env';
import type { Estimate } from './ledger';
import { mock } from './mock';

/** The models the app uses, as it uses them with the user's own key. */
export const MODELS = {
  entry: 'gpt-6.1-sol',
  brief: 'gpt-6.1-sol',
  chat: 'gpt-6.1-sol',
  decide: 'gpt-6-luna',
  offer: 'gpt-6-luna',
  note: 'gpt-6-luna',
  split: 'gpt-6-luna',
  picture: 'gpt-image-2.5-sunburst',
  speech: 'gpt-audio-1.5',
  transcribe: 'gpt-transcribe',
} as const;
export const VOICE = 'marin';

/**
 * Dollars per million tokens, which is micro-dollars per token (October 2026 list prices). Input written to OpenAI's
 * prompt cache costs a quarter more than plain input, and read from it a tenth: the entry's instructions (2,150
 * tokens) are written there whenever no request in the last few minutes read them.
 */
const TEXT_PRICES: Record<string, { input: number; cacheWrite: number; cached: number; output: number }> = {
  'gpt-6.1-sol': { input: 2, cacheWrite: 2.5, cached: 0.2, output: 10 },
  'gpt-6-luna': { input: 0.1, cacheWrite: 0.125, cached: 0.01, output: 0.5 },
};
const IMAGE_PRICES = { text: 5, output: 30 };

export interface Usage {
  input_tokens?: number;
  output_tokens?: number;
  input_tokens_details?: { cached_tokens?: number; cache_write_tokens?: number; text_tokens?: number };
}

/** What a text response cost us, in micro-dollars. */
export function textCost(model: string, usage: Usage | undefined): number {
  const price = TEXT_PRICES[model];
  const input = usage?.input_tokens ?? 0;
  const cached = usage?.input_tokens_details?.cached_tokens ?? 0;
  const written = usage?.input_tokens_details?.cache_write_tokens ?? 0;
  return Math.ceil((input - cached - written) * price.input + written * price.cacheWrite + cached * price.cached
    + (usage?.output_tokens ?? 0) * price.output);
}

/**
 * About how many tokens a text comes to, rather too many than too few: a token is some four letters of English, and
 * hardly more than one character of Chinese. Measured on a whole wall's words, it comes out a fifth above.
 */
export function tokens(text: string): number {
  let plain = 0;
  for (let at = 0; at < text.length; at++) {
    const code = text.charCodeAt(at);
    if (code === 32 || (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)) plain++;
  }
  return Math.ceil(plain / 3 + text.length - plain);
}

/** What asking for a text may cost, `sent` tokens of it answered with `usual`, and at the very most with `most`. */
export function textEstimate(model: string, sent: number, usual: number, most: number): Estimate {
  const cost = (output: number) => textCost(model, { input_tokens: sent, output_tokens: output });
  return { needs: cost(usual), most: cost(most), least: cost(0) };
}

/** What a picture cost us, in micro-dollars. */
export function imageCost(usage: Usage | undefined): number {
  const text = usage?.input_tokens_details?.text_tokens ?? usage?.input_tokens ?? 0;
  return Math.ceil(text * IMAGE_PRICES.text + (usage?.output_tokens ?? 0) * IMAGE_PRICES.output);
}

/** A medium picture: for one the safety system turned down after drawing it, whose usage isn't given. */
export const PICTURE_COST = 15_200;

/**
 * What writing out `seconds` of speech cost us, in micro-dollars: gpt-transcribe is billed by the minute of audio,
 * $0.0045 (November 2026 list price).
 */
export function transcribeCost(seconds: number): number {
  return Math.ceil(seconds * 75);
}

/**
 * What the app is told when OpenAI refuses. What is wrong with the thing asked, a picture its safety system turned down
 * above all, goes on as OpenAI said it. The rest is between OpenAI and Cue: asked too often, out of credit, over the
 * month's limit. Its words for that name Cue's own account and talk of its bills, so the app hears only that AI can't be
 * had just now, and the server's log which it was.
 */
export function refusal(status: number, answer: string): { status: number; body: string } {
  if (status < 500 && ![401, 403, 429].includes(status)) return { status, body: answer };
  let code: unknown;
  try {
    code = JSON.parse(answer)?.error?.code;
  } catch {
    // Not even an error of its own, as from something in between.
  }
  return { status: 503, body: JSON.stringify({ error: ours(status >= 500 ? 'server_error' : code) }) };
}

/** The same for a failure in the middle of an answer, an event of its stream. */
export function failure(event: any): object {
  const code = String(event.response?.error?.code ?? event.code ?? '');
  if (!/server|overload|limit|quota|credit|billing|key|slow_down/.test(code)) return event;
  return { type: 'response.failed', response: { status: 'failed', error: ours(code) } };
}

function ours(code: unknown): { code: string; message: string } {
  console.error(`OpenAI refused: ${code}`);
  return /server_error|overloaded|rate_limit_exceeded|slow_down/.test(String(code))
    ? { code: 'server_error', message: 'AI is busy. Try again in a moment.' }
    : { code: 'server_error', message: 'AI isn’t available right now. No points were taken. Try again later.' };
}

/** Asks OpenAI (or, in local development, `mock`) at `path` under /v1. */
export function openai(env: Env, path: string, body: unknown): Promise<Response> {
  if (env.MOCK_OPENAI === '1') return mock(path, body);
  return fetch(`https://api.openai.com/v1/${path}`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${env.OPENAI_API_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
}

/** The same, for what is sent as a form, as audio to be written out is. */
export function openaiForm(env: Env, path: string, form: FormData): Promise<Response> {
  if (env.MOCK_OPENAI === '1') return mock(path, Object.fromEntries([...form.entries()].filter(([, v]) => typeof v === 'string')));
  return fetch(`https://api.openai.com/v1/${path}`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${env.OPENAI_API_KEY}` },
    body: form,
  });
}
