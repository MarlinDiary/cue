import { isHeard } from './audio';
import { base64ToBytes, type Env, sha256Hex } from './env';
import type { Estimate } from './ledger';
import { MODELS, openai, tokens, VOICE } from './openai';
import { prompts } from './prompts';

/**
 * How many times a text is read before it is given up. OpenAI's last model that did nothing but read, gpt-4o-mini-tts, is
 * shut down on 2027-01-06, and the one that took its place talks. So what it says is checked before anyone hears it: now
 * and then it makes a recording of nothing, or answers a text instead of reading it out (one in a hundred each, on 360
 * texts of the app's, 2026-12-27; the old one made as many of nothing). Those come right the second time.
 */
const TAKES = 2;

/** What OpenAI says a reading used. */
interface Usage {
  prompt_tokens?: number;
  completion_tokens?: number;
  completion_tokens_details?: { audio_tokens?: number };
}

/** Dollars per million tokens (December 2026 list prices): what is sent, and what is written and spoken of the answer. */
const PRICES = { sent: 2.5, written: 10, spoken: 64 };

/** What a reading cost us, in micro-dollars. */
function readingCost(usage: Usage | undefined): number {
  const spoken = usage?.completion_tokens_details?.audio_tokens ?? 0;
  return Math.ceil((usage?.prompt_tokens ?? 0) * PRICES.sent + ((usage?.completion_tokens ?? 0) - spoken) * PRICES.written
    + spoken * PRICES.spoken);
}

/**
 * About how many tokens a text comes to read aloud: 20 a second, for 0.8 seconds and a twelfth of one a character, as
 * measured on 368 texts. A figure or a Chinese character is a word by itself: a quarter of a second.
 */
function spokenTokens(text: string): number {
  const slow = text.match(/[0-9\u2e80-\uffef]/g)?.length ?? 0;
  return Math.ceil(20 * (0.8 + (text.length - slow) / 12 + slow / 4));
}

/** The most tokens a take may come to. No reading came to three times what was expected; what isn't one goes on and on. */
const mostTokens = (text: string) => 3 * spokenTokens(text) + 50;

/** What a take that comes to `spoken` tokens costs. */
const takeCost = (text: string, spoken: number) => readingCost({
  prompt_tokens: tokens(prompts.readingInstructions) + tokens(prompts.reading(text)),
  completion_tokens: spoken + tokens(text), completion_tokens_details: { audio_tokens: spoken } });

/** Whether an error only says that a take came to more than it may: it went on and on, as one that is no reading does. */
const ranOn = (status: number, body: string) => status === 400 && /max_tokens|output limit/.test(body);

export function readingEstimate(text: string): Estimate {
  const once = takeCost(text, spokenTokens(text));
  return { needs: once, most: TAKES * takeCost(text, mostTokens(text)), least: once };
}

/** Where a text's voice is kept: as read by the model before, which plays on, and as it is read now. */
export function readingNames(text: string): Promise<string[]> {
  return Promise.all([['gpt-4o-mini-tts', VOICE, prompts.speechInstructions], [MODELS.speech, VOICE, prompts.readingInstructions]]
    .map(async (shaping) => `speech/${await sha256Hex([...shaping, text].join('\u001f'))}.mp3`));
}

/** What a text says, however it is written: its letters and figures alone. */
const said = (text: string) => text.normalize('NFKD').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase();

/** Has a text read: the reading, if a take was right, or OpenAI's refusal, and what it all cost. */
export async function readAloud(env: Env, text: string): Promise<{ audio?: Uint8Array; refusal?: Response; cost: number }> {
  let cost = 0;
  for (let take = 0; take < TAKES; take++) {
    const upstream = await openai(env, 'chat/completions', {
      model: MODELS.speech,
      modalities: ['text', 'audio'],
      audio: { voice: VOICE, format: 'mp3' },
      temperature: 0.6,
      max_completion_tokens: mostTokens(text),
      store: false,
      messages: [{ role: 'system', content: prompts.readingInstructions }, { role: 'user', content: prompts.reading(text) }],
    });
    if (!upstream.ok) {
      const body = await upstream.text();
      if (!ranOn(upstream.status, body)) return { refusal: new Response(body, { status: upstream.status }), cost };
      // What it had said by then is not told: taken for all it could.
      cost += takeCost(text, mostTokens(text));
      continue;
    }
    const answer = await upstream.json<any>();
    cost += readingCost(answer.usage);
    const spoken = answer.choices?.[0]?.message?.audio;
    if (typeof spoken?.data !== 'string' || said(String(spoken.transcript)) !== said(text)) continue;
    const audio = base64ToBytes(spoken.data);
    if (isHeard(audio)) return { audio, cost };
  }
  return { cost };
}
