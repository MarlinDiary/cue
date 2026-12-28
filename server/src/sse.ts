import { failure, type Usage } from './openai';

export interface RelayHooks {
  /** Events sent before the stream's own. */
  head?: object[];
  /**
   * Whether there is another answer than the one being written, asked with what is written so far each time there is
   * more: undefined while that can't be told, null when there is none, or the events that are the answer, paid for
   * already. The app hears nothing until then, and OpenAI is told to stop when there is one.
   */
  instead?(text: string): Promise<object[] | null | undefined>;
  /** Called as the stream's last event arrives, with everything written and the usage; its events go out first. */
  end(text: string, usage: Usage | undefined): Promise<object[]>;
  /** Called instead when the stream stops before its end: the app went away, or OpenAI stopped. */
  abort(text: string, usage: Usage | undefined): Promise<void>;
}

/** An event stream of `events`, all at once, in the shape OpenAI streams its own. */
export function eventStream(events: object[]): Response {
  const body = events.map((event) => `data: ${JSON.stringify(event)}\n\n`).join('');
  return new Response(body, { headers: { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' } });
}

/**
 * Passes OpenAI's event stream on to the app as it comes, line by line, noting the text written and, at the end, the
 * usage, so the request can be paid for before the app hears it is over. OpenAI is told to stop as soon as the app goes
 * away, which `request` tells: what is written to nobody may never be refused.
 */
export function relay(request: Request, upstream: Response, ctx: ExecutionContext, hooks: RelayHooks): Response {
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();
  const reader = upstream.body!.getReader();
  const encoder = new TextEncoder();
  const send = (text: string) => writer.write(encoder.encode(text));
  const sendEvent = (event: object) => send(`data: ${JSON.stringify(event)}\n\n`);

  const stop = () => {
    reader.cancel().catch(() => {});
    writer.abort().catch(() => {});
  };
  if (request.signal.aborted) stop();
  else request.signal.addEventListener('abort', stop);

  ctx.waitUntil((async () => {
    const decoder = new TextDecoder();
    let buffer = '';
    let text = '';
    let usage: Usage | undefined;
    let ended = false;
    // An `event:` line waits for its `data:` line, so events of our own never land between the two.
    let held = '';
    // What came while it wasn't known yet whether there is another answer.
    let kept: string | null = '';
    const goOn = async () => {
      if (kept === null) return;
      for (const event of hooks.head ?? []) await sendEvent(event);
      if (kept) await send(kept);
      kept = null;
    };
    try {
      if (!hooks.instead) await goOn();
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        let newline: number;
        while ((newline = buffer.indexOf('\n')) >= 0) {
          let line = buffer.slice(0, newline + 1);
          buffer = buffer.slice(newline + 1);
          if (line.startsWith('event:')) {
            held += line;
            continue;
          }
          if (line.startsWith('data:')) {
            let event: any;
            try {
              event = JSON.parse(line.slice(5));
            } catch {
              event = undefined;
            }
            if (event?.type === 'response.output_text.delta' && typeof event.delta === 'string') {
              text += event.delta;
              const answer = kept === null ? null : await hooks.instead!(text).catch(() => null);
              if (answer) {
                ended = true;
                await reader.cancel().catch(() => {});
                for (const event of answer) await sendEvent(event);
                await writer.close();
                return;
              }
              if (answer === null) await goOn();
            }
            // Over before it was known: this is the answer.
            if (/^(response\.(completed|incomplete|failed)|error)$/.test(event?.type)) await goOn();
            // OpenAI's own failure, which it doesn't charge for unless it says so.
            if (event?.type === 'response.failed' || event?.type === 'error') {
              usage = event.response?.usage ?? {};
              line = `data: ${JSON.stringify(failure(event))}\n`;
            }
            // An answer that came to all it may be is over too, and paid for like any other.
            if (event?.type === 'response.completed' || event?.type === 'response.incomplete') {
              usage = event.response?.usage;
              const last = await hooks.end(text, usage);
              ended = true;
              for (const extra of last) await sendEvent(extra);
            }
          }
          if (kept === null) await send(held + line);
          else kept += held + line;
          held = '';
        }
      }
      await goOn();
      if (held || buffer) await send(held + buffer);
      await writer.close();
    } catch (error) {
      await reader.cancel().catch(() => {});
      await writer.abort(error).catch(() => {});
    } finally {
      if (!ended) await hooks.abort(text, usage);
    }
  })());

  return new Response(readable, { headers: { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' } });
}
