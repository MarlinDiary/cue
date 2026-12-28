import { type Env, sha256Hex } from './env';
import { MODELS, openai } from './openai';
import { prompts } from './prompts';

/** The entries' shape and prompts: an entry written for an older one is written again rather than given out. */
export const ENTRY_VERSION = 4;

/** What two inputs or headwords that are the same thing have in common. */
export function keyOf(text: string): string {
  return text.trim().replace(/\s+/g, ' ').toLowerCase();
}

/**
 * The library's entry for what was typed, if someone has added it before, or if it is Chinese the library knows the
 * English of: its key and its JSON, for Chinese with what was asked in it, as an entry written for it would have.
 */
export async function lookup(env: Env, input: string): Promise<{ key: string; entry: string } | null> {
  const hit = await env.DB.prepare(`SELECT library.key AS key, library.entry AS entry FROM aliases
    JOIN library ON library.key = aliases.key
    WHERE aliases.input = ?1 AND library.version = ?2 AND library.entry_withheld = 0`)
    .bind(keyOf(input), ENTRY_VERSION)
    .first<{ key: string; entry: string }>();
  return hit && /[㐀-鿿]/.test(input) ? withQuestion(hit, `「${input.trim()}」用英语怎么说？`) : hit;
}

const withQuestion = ({ key, entry }: { key: string; entry: string }, question: string) =>
  ({ key, entry: JSON.stringify({ ...JSON.parse(entry), question }) });

/** What the entry being written begins with (`prompts.entrySchema`): the word, what was asked, and the card's line. */
const BEGUN = /^\s*\{\s*"headword"\s*:\s*("(?:[^"\\]|\\.)*")\s*,\s*"question"\s*:\s*(null|"(?:[^"\\]|\\.)*")\s*,(?:\s*"summary"\s*:\s*("(?:[^"\\]|\\.)*")\s*,)?/;
/** That takes no more than this many characters. */
const BEGINNING = 1_200;
/** How the model marks what was typed as misspelt, in the entry's question (entry-instructions.txt). */
const MISSPELT = '（拼写有误）';
/** A question for the word and no more, as the model puts it: "「推迟」用英语怎么说？", "ubiquitous 是什么意思？". */
const ONLY_THE_WORD = /(怎么说|怎么读|怎么念|怎么写|怎么拼|什么意思)？?$|^(how (do|would) (I|you) say|what does .+ mean)\b/i;

/**
 * The library's entry for the word the model has just found for what was typed: in Chinese, as a question, misspelt, or in
 * a form nobody has typed yet, none of which the library knows by itself (user, 2026-12-28, of the words put in it:
 * "以后我问到单词的时候，可能会直接拿出来"). With what was asked in it, as an entry written for it would have. Undefined
 * until the model has got that far; null when the library hasn't the word, or when a new entry would be another one: its
 * card would show another meaning, or more was asked than which word it is.
 */
export async function found(env: Env, input: string, written: string): Promise<{ key: string; entry: string } | null | undefined> {
  const begun = BEGUN.exec(written);
  if (!begun) return written.length < BEGINNING ? undefined : null;
  const [headword, question] = [JSON.parse(begun[1]) as string, JSON.parse(begun[2]) as string | null];
  const asked = question !== null && !question.endsWith(MISSPELT);
  if (asked && !ONLY_THE_WORD.test(question)) return null;
  if (asked && !begun[3]) return written.length < BEGINNING ? undefined : null;
  const hit = await lookup(env, headword);
  if (!hit) return null;
  if (question === null) {
    // Typed as itself, in another form: the library knows it by that one too from now on.
    if (isPlain(input, hit.key)) await alias(env, input, hit.key).run();
    return hit;
  }
  if (asked && !await sameMeaning(env, headword, JSON.parse(begun[3]), JSON.parse(hit.entry).summary)) return null;
  return withQuestion(hit, question);
}

/** The first meaning on a card, which its picture shows: "n. 银行  v. 存钱" → "银行". */
const firstMeaning = (summary: string) => summary.trim().split(/\s{2,}/)[0].replace(/^[a-z. ]+\.\s*/i, '');

/** The least sure the model must be that two meanings are the same. */
const SURE = 0.7;

/**
 * Whether two cards of a word say the same of it first. Mostly word for word; otherwise a quick question to OpenAI's
 * Decisions API, a quarter to half a second. When no answer comes in time, a new entry is written.
 */
async function sameMeaning(env: Env, headword: string, wanted: string, there: string): Promise<boolean> {
  if (firstMeaning(wanted) === firstMeaning(there)) return true;
  const response = await Promise.race([
    openai(env, 'decisions', {
      model: MODELS.decide,
      input: `${headword}\nLooked for: ${firstMeaning(wanted)}\nOn the card: ${firstMeaning(there)}`,
      questions: [{ type: 'choice', name: 'meaning', instructions: prompts.sameMeaningInstructions, choices: [
        { value: 'same', description: 'The same meaning in other words.' },
        { value: 'different', description: 'Another meaning.' },
      ] }],
    }),
    new Promise<null>((resolve) => setTimeout(() => resolve(null), 1_500)),
  ]);
  if (!response?.ok) return false;
  const answer = (await response.json<any>())?.answers?.[0];
  return answer?.choice === 'same' && answer.confidence >= SURE;
}

/** What was typed is little more than the word itself: much more could have told the model what to write for everyone. */
const isPlain = (input: string, key: string) => keyOf(input).length <= key.length * 2 + 5;

const alias = (env: Env, input: string, key: string) =>
  env.DB.prepare('INSERT OR REPLACE INTO aliases (input, key) VALUES (?1, ?2)').bind(keyOf(input), key);

/**
 * Keeps an entry just written for everyone who adds the word after: only one for what was typed as it is, correctly,
 * since an entry written for a question or a misspelling records it (`question`), and that is the user's own.
 */
export async function remember(env: Env, input: string, text: string): Promise<void> {
  let entry: any;
  try {
    entry = JSON.parse(text);
  } catch {
    return;
  }
  if (entry?.question != null || typeof entry?.headword !== 'string' || typeof entry?.pictureIdea !== 'string') return;
  const key = keyOf(entry.headword);
  if (!key || !isPlain(input, key)) return;
  const ideaHash = await sha256Hex(entry.pictureIdea);
  await env.DB.batch([
    env.DB.prepare(`INSERT INTO library (key, headword, entry, version, idea_hash, picture, hits, created_at)
      VALUES (?1, ?2, ?3, ?4, ?5, NULL, 0, ?6)
      ON CONFLICT (key) DO UPDATE SET headword = excluded.headword, entry = excluded.entry, version = excluded.version,
        idea_hash = excluded.idea_hash, picture = NULL, created_at = excluded.created_at, entry_withheld = 0,
        picture_withheld = 0
      WHERE library.version < excluded.version`)
      .bind(key, entry.headword, text, ENTRY_VERSION, ideaHash, Date.now()),
    alias(env, input, key),
    env.DB.prepare('INSERT OR IGNORE INTO aliases (input, key) VALUES (?1, ?1)').bind(key),
  ]);
}

export async function counted(env: Env, key: string): Promise<void> {
  await env.DB.prepare('UPDATE library SET hits = hits + 1 WHERE key = ?1').bind(key).run();
}

/** The picture already drawn for a brief, when it is a library entry's. */
export async function pictureFor(env: Env, idea: string): Promise<R2ObjectBody | null> {
  const row = await env.DB.prepare(`SELECT picture FROM library
    WHERE idea_hash = ?1 AND version = ?2 AND picture IS NOT NULL AND picture_withheld = 0`)
    .bind(await sha256Hex(idea), ENTRY_VERSION).first<{ picture: string }>();
  return row && env.LIBRARY.get(row.picture);
}

/**
 * Keeps a picture just drawn for everyone who adds the word after, when its brief is a library entry's and it is the
 * first. Looked for only now that it is drawn: the app has it drawn while the entry is still being written, before the
 * library has it.
 */
export async function keepPicture(env: Env, idea: string, png: Uint8Array): Promise<void> {
  const ideaHash = await sha256Hex(idea);
  const row = await env.DB.prepare(`SELECT key FROM library
    WHERE idea_hash = ?1 AND version = ?2 AND picture IS NULL AND picture_withheld = 0`)
    .bind(ideaHash, ENTRY_VERSION).first<{ key: string }>();
  if (!row) return;
  const name = `pictures/v${ENTRY_VERSION}/${await sha256Hex(row.key)}.png`;
  await env.LIBRARY.put(name, png, { httpMetadata: { contentType: 'image/png' } });
  await env.DB.prepare('UPDATE library SET picture = ?1 WHERE key = ?2 AND idea_hash = ?3 AND picture IS NULL')
    .bind(name, row.key, ideaHash).run();
}

/** Gives a reported entry or picture to nobody else until it has been looked at (README, Reports). Returns its key. */
export async function withhold(env: Env, kind: 'entry' | 'picture', idea: string): Promise<string | null> {
  const row = await env.DB.prepare(`UPDATE library SET ${kind}_withheld = 1 WHERE idea_hash = ?1 RETURNING key`)
    .bind(await sha256Hex(idea)).first<{ key: string }>();
  return row?.key ?? null;
}
