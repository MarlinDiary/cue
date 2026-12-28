// What the App Store signs, and what it gives: packs, refunds, free points, and what may be given away in a day.
import { verifySigned } from '../src/apple';
import { Account, bought, certificates, check, finish, installed, often, POINT, rows, run, sign } from './helpers';

const root = certificates.rootHash;
const buy = async (account: Account, transaction: object, by: 'appStore' | 'xcode' = 'appStore') =>
  account.post('/v1/purchase', { transaction: await sign(transaction, by) });
const claim = async (account: Account, install: object, path = '/v1/free-points') =>
  account.post(path, { appTransaction: await sign(install) });
const notify = async (type: string, transaction: object) => new Account().post('/v1/apple/notifications', {
  signedPayload: await sign({ notificationType: type, signedDate: Date.now(), data: { environment: 'Production',
    bundleId: 'com.chenye.cue', signedTransactionInfo: await sign(transaction) } }) });

// Signatures.
{
  const pack = bought(new Account(), 20);
  const refusal = (jws: string, root?: string) => verifySigned(jws, { allowXcode: false, root }).then(() => 'taken', (error) => error.message);
  check((await verifySigned(await sign(pack), { allowXcode: false, root })).transactionId === pack.transactionId, 'a chain up to the root verifies');
  check(/Not signed by Apple/.test(await refusal(await sign(pack))), 'another root than Apple’s is refused');
  check(/signature/.test(await refusal(await sign(pack, 'forged'), root)), 'a forged signature is refused');
  check(/App Store/.test(await refusal(await sign(pack, 'plain'), root)), 'a leaf without Apple’s mark is refused');
  check(/outside local/.test(await refusal(await sign({ ...pack, environment: 'Xcode' }, 'xcode'), root)), 'Xcode’s is refused outside local development');
  const garbled = `${Buffer.from('{"alg":"ES256","x5c":["AAAA"]}').toString('base64url')}.${Buffer.from('{}').toString('base64url')}.AAAA`;
  check(/Unreadable/.test(await refusal(garbled, root)), 'certificates that aren’t any are refused');
  check((await new Account().post('/v1/apple/notifications', { signedPayload: garbled })).status === 400, 'and at the server');
}

// A pack.
{
  const buyer = new Account();
  const pack = bought(buyer, 48);
  const first = await buy(buyer, pack);
  check(first.status === 200 && first.body.points === 48 && first.body.credited === 48, 'a pack gives its points, to an account opened for it', first.body);
  const again = await buy(buyer, pack);
  check(again.body.points === 48 && again.body.credited === 48, 'sent again, it gives nothing more', again.body);
  const other = await buy(new Account(), pack);
  check(other.status === 400 && other.code === 'bad_transaction', 'another account can’t claim it');
  check((await buy(buyer, { ...bought(buyer, 48), bundleId: 'com.example.other' })).status === 400, 'another app’s is refused');
  check((await buy(buyer, { ...bought(buyer, 48), productId: 'com.chenye.cue.points.9999' })).status === 400, 'an unknown product is refused');
  check((await buy(buyer, { ...bought(buyer, 48), revocationDate: Date.now() })).status === 400, 'a refunded one is refused');

  const deleted = new Account();
  await deleted.send('DELETE', '/v1/account');
  const next = new Account();
  const waiting = bought(deleted, 20);
  check((await buy(next, waiting)).body.points === 20 && (await buy(new Account(), waiting)).body.credited === 0,
    'one bought for an account deleted before it came goes to the next, once');
  check((await buy(next, { ...bought(next, 20), appAccountToken: undefined })).status === 400, 'one bought for no account is refused');

  const at = bought(buyer, 120);
  const jws = await sign(at);
  const answers = await Promise.all(Array.from({ length: 20 }, () => buyer.post('/v1/purchase', { transaction: jws })));
  check(answers.every((answer) => answer.status === 200) && await buyer.points() === 168, 'sent twenty times at once, it is credited once', await buyer.points());
  for (let n = 0; n < 5; n++) await buy(buyer, bought(buyer, 240));
  check(await buyer.points() === 1_368, 'packs that are paid for have no limit', await buyer.points());
}

// Refunds.
{
  const buyer = new Account();
  const pack = bought(buyer, 20);
  await buy(buyer, pack);
  check((await notify('REFUND', pack)).status === 200 && await buyer.points() === 0, 'a refund takes a pack’s points back', await buyer.points());
  await notify('REFUND', pack);
  check(await buyer.points() === 0, 'told twice, it takes them once');
  check((await buy(buyer, pack)).body.points === 0, 'the refunded pack sent again gives nothing');
  const late = bought(buyer, 20);
  await notify('REFUND', late);
  const answer = await buy(buyer, late);
  check(answer.status === 200 && answer.body.credited === 0 && await buyer.points() === 0, 'one refunded before the app sent it gives nothing', answer.body);
  const spent = bought(buyer, 48);
  await buy(buyer, spent);
  await buyer.post('/v1/dev/grant', { points: -40 });
  await notify('REFUND', spent);
  check(await buyer.points() === -40, 'points already spent are owed', await buyer.points());
}

// Free points.
{
  const account = new Account();
  const install = installed();
  const first = await claim(account, install);
  check(first.status === 200 && first.body.credited === 5 && first.body.points === 5, 'an App Store install gets 5 points', first.body);
  check((await claim(account, install)).body.points === 5, 'asked again, it gives nothing more');
  const second = await claim(new Account(), install);
  check(second.status === 200 && second.body.credited === 0 && second.body.points === 0, 'another account with the same install gets none', second.body);
  await Promise.all(Array.from({ length: 10 }, async () => claim(new Account(), { ...install, appTransactionId: '77' })));
  check(rows(`SELECT coalesce(sum(balance), 0) AS sum FROM accounts WHERE id IN (SELECT account FROM purchases WHERE transaction_id = 'install-77')`)[0].sum === 5 * POINT,
    'ten accounts at once with one install get it once');
  check((await claim(account, { ...installed(), bundleId: 'com.example.other' })).code === 'bad_install', 'another app’s install is refused');
  check((await account.post('/v1/free-points', { appTransaction: await sign(installed(), 'forged') })).code === 'bad_install', 'a forged one is refused');

  const tester = new Account();
  const answer = await claim(tester, installed({ receiptType: 'Sandbox' }), '/v1/test-points');
  check(answer.body.credited === 50 && answer.body.points === 50 && answer.body.testPoints.left === 0 && answer.body.testPoints.limit === 50,
    'an install TestFlight made gets 50, as the versions there ask for them', answer.body);
  check((await new Account().send('GET', '/v1/account')).body.testPoints.left === 50, 'and a new account hears it can have them');

  const given = rows(`SELECT count(*) AS n FROM purchases WHERE product = 'free'`)[0].n;
  const answers = await often(210 - given, () => claim(new Account(), installed()));
  const taken = answers.filter((answer) => answer.status === 200).length;
  check(taken === 200 - given, 'two hundred installs a day get them, however many ask at once', { taken, before: given });
  const later = new Account();
  const missed = installed();
  const refused = await claim(later, missed);
  check(refused.status === 429 && refused.code === 'given_out' && later.micros === undefined
    && !rows('SELECT 1 FROM purchases WHERE transaction_id = ?', `install-${missed.appTransactionId}`).length, 'the next is told tomorrow, and nothing is noted', refused.body);
  run(`UPDATE purchases SET created_at = created_at - 86400000 WHERE product = 'free'`);
  check((await claim(later, missed)).body.credited === 5, 'and gets them then');
}

// Packs that cost nothing: TestFlight's and App Review's.
{
  const reviewer = new Account();
  const install = { environment: 'Sandbox', appTransactionId: '88' };
  for (const pack of [20, 48, 120, 240]) await buy(reviewer, bought(reviewer, pack, install));
  check(await reviewer.points() === 428, 'a reviewer who takes all four packs has all their points', await reviewer.points());
  check((await buy(reviewer, bought(reviewer, 48, install))).body.credited === 48, 'and one of them again');
  const more = bought(reviewer, 120, install);
  const refused = await buy(reviewer, more);
  check(refused.status === 429 && refused.code === 'given_out' && await reviewer.points() === 476, 'more than that has to wait', refused.body);
  const other = new Account();
  check((await buy(other, bought(other, 48, install))).status === 429, 'for another account of the same download too');
  const tester = new Account();
  check((await buy(tester, bought(tester, 240, { environment: 'Sandbox' }))).body.credited === 240, 'someone else has their own');
  const third = new Account();
  check((await buy(third, bought(third, 240, { environment: 'Sandbox' }))).body.credited === 240, 'and a third');
  const fourth = new Account();
  check((await buy(fourth, bought(fourth, 48, { environment: 'Sandbox' }))).status === 429, 'until a thousand points are gone for the day');
  check((await buy(fourth, bought(fourth, 48))).body.credited === 48, 'a pack that is paid for comes at once all the same');
  run(`UPDATE purchases SET created_at = created_at - 86400000 WHERE environment = 'Sandbox'`);
  check((await buy(reviewer, more)).body.credited === 120, 'the next day the pack that waited comes', await reviewer.points());
  check((await buy(reviewer, bought(reviewer, 240, install))).body.credited === 240, 'and a second review sees a pack arrive');
  run(`UPDATE purchases SET created_at = created_at - 86400000 WHERE environment = 'Sandbox'`);
  const xcode = new Account();
  const testing = await buy(xcode, bought(xcode, 20, { environment: 'Xcode', appTransactionId: '0' }), 'xcode');
  check(testing.body.credited === 20 && rows('SELECT install FROM purchases WHERE account = ?', xcode.id)[0].install === null, 'Xcode’s give theirs too', testing.body);
}

// What was there before the migrations.
{
  const old = { Authorization: `Bearer a0000000-0000-4000-8000-000000000000.${'z'.repeat(43)}`, 'Content-Type': 'application/json' };
  const account = Object.assign(new Account(), { id: 'a0000000-0000-4000-8000-000000000000', headers: old });
  const before = await account.send('GET', '/v1/account');
  check(before.body.points === 20 && before.body.testPoints.left === 0, 'an account from before keeps its points', before.body);
  const again = await claim(account, installed({ receiptType: 'Sandbox', appTransactionId: '1' }));
  check(again.body.credited === 50 && again.body.points === 20, 'and isn’t given its test points twice', again.body);
  const wrong = Object.assign(new Account(), { headers: { ...old, Authorization: old.Authorization.replace(/z$/, 'y') } });
  check((await wrong.send('GET', '/v1/account')).status === 401, 'another secret doesn’t open it');
}

finish();
