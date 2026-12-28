/** The boxes an MP4 file is made of, or one of its boxes, between two places in it. */
function* boxes(file: DataView, from: number, to: number): Generator<{ type: string; from: number; to: number }> {
  while (from + 8 <= to) {
    let size = file.getUint32(from);
    let head = 8;
    if (size === 1 && from + 16 <= to) {
      size = Number(file.getBigUint64(from + 8));
      head = 16;
    }
    if (size === 0) size = to - from;
    if (size < head || from + size > to) return;
    const type = String.fromCharCode(...[4, 5, 6, 7].map((at) => file.getUint8(from + at)));
    yield { type, from: from + head, to: from + size };
    from += size;
  }
}

/** Samples in one frame of AAC. */
const FRAME = 1_024;

/**
 * How long a recording is, in seconds, or null if it isn't one the app makes: an MP4 file with one track, AAC, all of it
 * described in one place. OpenAI charges by the length of what it writes out, and a file of silence small enough to send
 * can last more than an hour, so its frames are counted before it is.
 */
export function secondsOf(recording: Uint8Array): number | null {
  const file = new DataView(recording.buffer, recording.byteOffset, recording.byteLength);
  const within = (at: { from: number; to: number } | undefined, type: string) =>
    at && [...boxes(file, at.from, at.to)].find((box) => box.type === type);
  const top = [...boxes(file, 0, recording.byteLength)];
  // A file can also go on in pieces, each with frames of its own.
  if (top.some((box) => box.type === 'moof')) return null;
  const movie = top.find((box) => box.type === 'moov');
  const tracks = movie ? [...boxes(file, movie.from, movie.to)].filter((box) => box.type === 'trak') : [];
  if (tracks.length !== 1) return null;
  const media = within(tracks[0], 'mdia');
  const header = within(media, 'mdhd');
  const table = within(within(media, 'minf'), 'stbl');
  const [format, sizes] = [within(table, 'stsd'), within(table, 'stsz')];
  if (!header || !format || !sizes || header.to - header.from < 20 || format.to - format.from < 16
    || sizes.to - sizes.from < 12 || file.getUint32(header.from) !== 0
    || file.getUint32(format.from + 12) !== 0x6d703461) return null; // 'mp4a'
  const rate = file.getUint32(header.from + 12);
  // As many as its frames play, or as it says itself, whichever is longer.
  return rate < 8_000 ? null : Math.max(file.getUint32(sizes.from + 8) * FRAME, file.getUint32(header.from + 16)) / rate;
}

/** The largest number each of MP3's code books can write. */
const LARGEST = [0, 1, 2, 2, 0, 3, 3, 5, 5, 5, 7, 7, 7, 15, 0, 15,
  ...[1, 2, 3, 4, 6, 8, 10, 13, 4, 5, 6, 7, 8, 9, 11, 13].map((bits) => 14 + 2 ** bits)];
/** The kilobits and the samples a second an MP3's frame can have, at the low rates voices are made in. */
const KILOBITS = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0];
const SAMPLES = [22_050, 24_000, 16_000, 0];

/**
 * Whether anything can be heard in a voice: a model that reads aloud makes one of nothing now and then, as long as another
 * and not always smaller. Decoding it takes longer than a request has, but each of its frames says how far its numbers are
 * scaled, and by the code books it uses how large they get, which is how loud it can be. Of 875 (2026-12-27), those with
 * nothing in them came to 44 decibels below full scale at the most, and all others to 19 at the least. One that isn't
 * such a file, mono and at a low rate, is taken to be heard: there is no telling.
 */
export function isHeard(voice: Uint8Array): boolean {
  let at = 0;
  // Past what a file may tell of itself first (ID3).
  if (voice[0] === 0x49 && voice[1] === 0x44 && voice[2] === 0x33) {
    at = 10 + voice.subarray(6, 10).reduce((size, byte) => size * 128 + byte, 0);
  }
  for (let frames = 0; at + 13 <= voice.length; frames++) {
    const size = Math.floor(72_000 * KILOBITS[voice[at + 2] >> 4] / SAMPLES[(voice[at + 2] >> 2) & 3]) + ((voice[at + 2] >> 1) & 1);
    // Every frame starts with eleven ones, then says that it is this kind, "MPEG-2 Layer III", and mono.
    if (voice[at] !== 0xff || (voice[at + 1] & 0xfe) !== 0xf2 || voice[at + 3] >> 6 !== 3 || !(size > 13) || size === Infinity) {
      return frames === 0;
    }
    const from = 8 * (at + (voice[at + 1] & 1 ? 4 : 6));
    const bits = (first: number, count: number) => {
      let value = 0;
      for (let bit = from + first; bit < from + first + count; bit++) value = value * 2 + ((voice[bit >> 3] >> (7 - (bit & 7))) & 1);
      return value;
    };
    const [large, scale, isSplit] = [bits(21, 9), bits(30, 8), bits(47, 1)];
    const books = isSplit ? [51, 56] : [48, 53, 58];
    const largest = large ? Math.max(...books.map((book) => LARGEST[bits(book, 5)])) : Math.min(bits(9, 12), 1);
    if (largest && 20 * Math.log10(2 ** ((scale - 210) / 4) * largest ** (4 / 3)) > -32) return true;
    at += size;
  }
  return false;
}
