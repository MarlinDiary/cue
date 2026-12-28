import { Buffer } from 'node:buffer';

export interface Env {
  DB: D1Database;
  LIBRARY: R2Bucket;
  ADDRESS_LIMIT: RateLimit;
  ACCOUNT_LIMIT: RateLimit;
  SMALL_LIMIT: RateLimit;
  REPORT_LIMIT: RateLimit;
  OPENAI_API_KEY: string;
  BUNDLE_ID: string;
  MOCK_OPENAI: string;
  ALLOW_XCODE_TRANSACTIONS: string;
  DEV_GRANTS: string;
  /** SHA-256 of a root certificate the tests made, to sign as the App Store does (`test/run.sh`): local only. */
  TEST_ROOT?: string;
}

/** An answer to the app other than the one it asked for: `code` is what the app acts on, `message` what it may show. */
export class HttpError extends Error {
  constructor(readonly status: number, readonly code: string, message: string, readonly headers: Record<string, string> = {}) {
    super(message);
  }

  response(): Response {
    return json({ error: { code: this.code, message: this.message } }, this.status, this.headers);
  }
}

export function json(value: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(value), { status, headers: { 'Content-Type': 'application/json', ...headers } });
}

/** What a request sent, read as JSON, but no more than `most` bytes of it: what is sent is what OpenAI is asked with. */
export async function readJSON(request: Request, most: number): Promise<any> {
  const tooLong = () => new HttpError(413, 'too_large', 'That’s too much to send at once.');
  if (Number(request.headers.get('Content-Length')) > most) throw tooLong();
  const chunks: Uint8Array[] = [];
  let length = 0;
  // Counted as it comes in as well: a request needn't say how long it is.
  for await (const chunk of request.body ?? []) {
    length += chunk.byteLength;
    if (length > most) throw tooLong();
    chunks.push(chunk);
  }
  const value = JSON.parse(new TextDecoder().decode(Buffer.concat(chunks)));
  if (typeof value !== 'object' || value === null) throw new HttpError(400, 'bad_request', 'Not an object.');
  return value;
}

export async function sha256Hex(data: string | ArrayBuffer | Uint8Array): Promise<string> {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data;
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

/** Base64 or base64url, decoded natively: a picture is a megabyte and a half of it, and a request on Workers' free
 * plan has 10 ms of CPU. */
export function base64ToBytes(base64: string): Uint8Array {
  return new Uint8Array(Buffer.from(base64, 'base64'));
}
