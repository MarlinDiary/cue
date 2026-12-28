// Makes the certificates the tests sign with (run.sh): a chain like the App Store's, a P-384 root, an intermediate and a
// P-256 leaf carrying Apple's marks, and one like Xcode's. Prints the root's SHA-256, for the server to take as Apple's.
import { writeFileSync } from 'node:fs';
import 'reflect-metadata';
import * as x509 from '@peculiar/x509';
import { sha256Hex } from '../src/env';

const P256 = { name: 'ECDSA', namedCurve: 'P-256' } as const;
const P384 = { name: 'ECDSA', namedCurve: 'P-384' } as const;
const keys = (algorithm: typeof P256 | typeof P384) =>
  crypto.subtle.generateKey(algorithm, true, ['sign', 'verify']) as Promise<CryptoKeyPair>;

async function certificate(subject: string, keys: CryptoKeyPair, issuer: { name: string; keys: CryptoKeyPair },
  hash: string, mark?: string) {
  return x509.X509CertificateGenerator.create({
    serialNumber: String(Math.floor(Math.random() * 1e9)), subject, issuer: issuer.name,
    notBefore: new Date(Date.now() - 86_400_000), notAfter: new Date(Date.now() + 86_400_000),
    publicKey: keys.publicKey, signingKey: issuer.keys.privateKey, signingAlgorithm: { name: 'ECDSA', hash },
    extensions: mark ? [new x509.Extension(mark, false, new Uint8Array([5, 0]))] : [],
  });
}

const [rootKeys, midKeys, leafKeys, otherKeys, xcodeKeys] = await Promise.all([keys(P384), keys(P384), keys(P256), keys(P256), keys(P256)]);
const root = await certificate('CN=Test Root', rootKeys, { name: 'CN=Test Root', keys: rootKeys }, 'SHA-384');
const above = { name: 'CN=Test Intermediate', keys: midKeys };
const mid = await certificate(above.name, midKeys, { name: 'CN=Test Root', keys: rootKeys }, 'SHA-384', '1.2.840.113635.100.6.2.1');
const leaf = await certificate('CN=Test Leaf', leafKeys, above, 'SHA-384', '1.2.840.113635.100.6.11.1');
const plain = await certificate('CN=Plain Leaf', leafKeys, above, 'SHA-384');
const xcodeName = 'CN=StoreKit Testing in Xcode';
const xcode = await certificate(xcodeName, xcodeKeys, { name: xcodeName, keys: xcodeKeys }, 'SHA-256');

const der = (certificate: x509.X509Certificate) => Buffer.from(certificate.rawData).toString('base64');
const jwk = (keys: CryptoKeyPair) => crypto.subtle.exportKey('jwk', keys.privateKey);
const rootHash = await sha256Hex(new Uint8Array(root.rawData));
writeFileSync(process.argv[2], JSON.stringify({
  rootHash,
  appStore: { chain: [leaf, mid, root].map(der), key: await jwk(leafKeys) },
  plain: { chain: [plain, mid, root].map(der), key: await jwk(leafKeys) },
  forged: { chain: [leaf, mid, root].map(der), key: await jwk(otherKeys) },
  xcode: { chain: [der(xcode)], key: await jwk(xcodeKeys) },
}));
console.log(rootHash);
