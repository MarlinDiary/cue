# Cue's server

A Cloudflare Worker that the app talks to for everything AI does, paid for in points (the versions with the user's own
OpenAI key, development's and the Mac's, ask OpenAI themselves):

- **Points.** An account is an id and a secret the app makes up (kept in the user's iCloud Keychain); balances are in
  micro-dollars of OpenAI cost, a point being 27,000 of them (about one new word). Every request holds what it may cost,
  worked out from what it sends, then is charged what OpenAI actually billed (`ledger.ts`); what goes wrong gives all of
  it back. Nothing the user typed is recorded in the ledger.
- **Purchases.** The app sends each App Store transaction; the server checks Apple's signature chain and credits it
  once (`apple.ts`, `routes.ts › purchase`). App Store Server Notifications take refunded points back. A new install
  gets 5 points, once for each Apple Account, and one made by TestFlight 50 (`freePoints`).
- **Deleted accounts.** `DELETE /v1/account` leaves nothing of one. What was bought or given keeps only the App Store's
  number for it, the product and the date, so that none of it is credited twice (`account.ts › forget`).
- **Two accounts of one user's.** Two devices asked to use AI before iCloud Keychain has brought them each other's account
  make one each. As soon as a device has both, the app has one put into the other (`account.ts › join`).
- **The shared library.** A word typed as it is, correctly, is written once and given to everyone who adds it after,
  with its picture, for 0.2 points (`library.ts`). Voices are kept the same way, free after the first. One asked for in
  Chinese, by a question or misspelt is looked up as well: the model first writes which word it is and what its card
  would say, and if the library has that one it is told to stop, and the library's entry is given with the question in it
  (`library.ts › found`). Chinese the library knows the English of (`aliases`) gets it at once.
- **Voices.** `gpt-audio-1.5` talks as well as reads, so a reading is only taken if it is the text, word for word, and can
  be heard; otherwise it is asked for once more (`reading.ts`). What `gpt-4o-mini-tts` read before it (shut down on
  2027-01-06) goes on being played.
- **OpenAI.** Requests are made with the server's own key and the app's own prompts (`../Cue/Resources/Prompts`), and
  answered in OpenAI's shapes, so the app reads both alike.

## What one can take

| | |
|---|---|
| What a request may send | 8 to 32 KB, 1 MB with a whole wall in it (`readJSON` in each route) |
| How often | 240 a minute for an account, and 600 of the voices and the questions asked while typing; 1,200 for an address (`wrangler.toml`) |
| How long an answer may be | 3,000 tokens for an entry, 6,000 in a conversation, fewer when few points are left (`routes.ts`) |
| Free points | 5 to an App Store install, 200 installs a day |
| Packs that cost nothing (TestFlight, App Review) | 500 points a day to an account or a download, 1,000 in all |
| TestFlight's installs | 50 points each, once: as many as the public link lets in |
| Reports | 5 a minute from one sender, 200 a day in all, and 1,000 at once |

A day of free points and packs all given out comes to $54 at the very most, TestFlight's installs apart. Set a monthly
spend limit for the OpenAI project as well, with **Enforce a hard limit** on (Project settings › Limits; an alert alone
stops nothing): it is the one limit nothing here can get around. Once it is reached, or the credit is used up, the app says
that AI isn't available and takes no points (`openai.ts › refusal`), and the Worker's log says why.

## Local development

```sh
npm install
npm test                                     # everything below, against a server and a store of its own
npx wrangler d1 migrations apply cue --local
npm run dev -- --port 8787 --ip 127.0.0.1    # .dev.vars: mock OpenAI, Xcode purchases, free points
```

Run the app with `-serverURL http://127.0.0.1:8787 -grantPoints 10`. `src/mock.ts` tells what can be typed to have
something go wrong.

## Reports

What a user reports is kept for 90 days in `reports`, with the day and nothing of who sent it. A library entry or
picture that is reported (`key`) is given to nobody else until it has been looked at. Look every day:

```sh
npx wrangler d1 execute cue --remote --command "SELECT id, day, kind, key, note, substr(content, 1, 400) AS content FROM reports ORDER BY id DESC LIMIT 20"
```

A picture's report has a small copy of it: `npx wrangler d1 execute cue --remote --json --command "SELECT content FROM
reports WHERE id = 1" | jq -r '.[0].results[0].content | fromjson.picture' | base64 -d > reported.jpg`. Then either give
the entry back, or drop it, and the next one who adds the word has it written again:

```sh
npx wrangler d1 execute cue --remote --command "UPDATE library SET entry_withheld = 0, picture_withheld = 0 WHERE key = 'the word'"
npx wrangler d1 execute cue --remote --command "DELETE FROM library WHERE key = 'the word'"
```

## Deployment

The database first, then the Worker: what is deployed goes on working with the new tables, not the other way round.

```sh
npx wrangler d1 migrations apply cue --remote
npm run deploy
```

The first time, before that:

1. `npx wrangler login` (opens Cloudflare in the browser).
2. `npx wrangler d1 create cue` and put the id it prints into `wrangler.toml` (`database_id`).
3. `npx wrangler r2 bucket create cue-library`.
4. Create an OpenAI project for the server with a monthly budget, and store its key:
   `npx wrangler secret put OPENAI_API_KEY` (paste it at the prompt; it never goes in a file).

The app asks at an address of our own (`routes` in `wrangler.toml`, `CueServer.production` in the app); deploying makes its
DNS record and certificate. After the first time, set the App Store Server Notifications URL (version 2) in App Store
Connect to `<the workers.dev URL it prints>/v1/apple/notifications`, and create the four consumable products in
`routes.ts › PRODUCTS`.

On Workers' free plan the database takes some 10,000 paid requests a day (100,000 rows written) and a request has 10 ms
of CPU, which a long answer can use up; the paid plan ($5 a month) has neither limit in practice.
