// Only something Apple signed, for this app, gets through. Needs `npm ci`.
import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import crypto from "node:crypto";
import fs from "node:fs";
import { APPLE_ROOT_CA_G3, signingKey, verifyJWS, verifyNotification, verifyTransaction } from "../supabase/functions/_shared/apple.mjs";
import { BUNDLE, DAY, makeApple, transaction } from "./apple_fixture.mjs";

const apple = makeApple();
const refused = async (promise, code) => assert.rejects(promise, (e) => (assert.equal(e.code, code), true), code);

// ── The real thing ────────────────────────────────────────────────────────
// The fingerprint macOS shows for Apple Root CA - G3 in its own store.
assert.equal(crypto.createHash("sha256").update(Buffer.from(APPLE_ROOT_CA_G3, "base64")).digest("hex").toUpperCase(), "63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179");
const real = JSON.parse(fs.readFileSync(new URL("./fixtures/apple_chain.json", import.meta.url), "utf8"));
const realChain = [real.leaf, real.intermediate, APPLE_ROOT_CA_G3];
const key = await signingKey(realChain, real.at);
assert.deepEqual(Buffer.from(await crypto.subtle.exportKey("raw", key)),
  new crypto.X509Certificate(Buffer.from(real.leaf, "base64")).publicKey.export({ type: "spki", format: "der" }).subarray(-65),
  "Apple's real chain passes, and gives the key Node reads from it");
await refused(signingKey(realChain, Date.UTC(2040, 0, 1)), "chain-date");
await refused(signingKey(realChain, NaN), "chain-date");

// ── A chain made like Apple's ─────────────────────────────────────────────
const good = apple.sign(transaction());
assert.equal((await verifyTransaction(good, apple.root)).originalTransactionId, "1001");
assert.equal((await verifyTransaction(apple.sign(transaction({ environment: "Sandbox", somethingNew: {} })), apple.root)).environment, "Sandbox");

// Forgeries.
await refused(verifyTransaction(good), "chain-root");                       // a perfect copy, but not Apple's root
await refused(verifyTransaction(good, makeApple().root), "chain-root");
const [h, p, s] = good.split(".");
const edited = Buffer.from(JSON.stringify(transaction({ productId: `${BUNDLE}.pro.lifetime`, signedDate: Date.now() }))).toString("base64url");
await refused(verifyJWS(`${h}.${edited}.${s}`, apple.root), "jws-signature");
await refused(verifyJWS(`${h}.${p}.${Buffer.alloc(64).toString("base64url")}`, apple.root), "jws-signature");
await refused(verifyJWS(`${h}.${p}.${s.slice(0, 40)}`, apple.root), "jws-signature");
// Our own leaf and middle with Apple's genuine root stapled on.
await refused(verifyJWS(apple.sign(transaction(), { x5c: [...apple.chain.slice(0, 2), APPLE_ROOT_CA_G3] })), "chain-intermediate");
// Our own leaf under Apple's genuine middle and root.
await refused(verifyJWS(apple.sign(transaction(), { x5c: [apple.chain[0], real.intermediate, APPLE_ROOT_CA_G3] })), "chain-leaf");
await refused(verifyJWS(makeApple({ leafSigner: crypto.generateKeyPairSync("ec", { namedCurve: "P-384" }) }).sign({}), apple.root), "chain-root");
for (const [broken, code] of [
  [{ leafSigner: crypto.generateKeyPairSync("ec", { namedCurve: "P-384" }) }, "chain-leaf"],
  [{ leafIssuer: "Somebody" }, "chain-leaf"],
  [{ leafOID: null }, "chain-purpose"],
  [{ leafOID: "1.2.840.113635.100.6.11.2" }, "chain-purpose"],
  [{ middleOID: null }, "chain-purpose"],
  [{ middleCA: false }, "chain-purpose"],
  [{ leafUntil: Date.now() - DAY }, "chain-date"],
]) {
  const other = makeApple(broken);
  await refused(verifyJWS(other.sign(transaction()), other.root), code);
}
// A certificate that has since expired was still good on the day it signed.
const old = makeApple({ leafUntil: Date.now() - DAY });
await verifyJWS(old.sign({ signedDate: Date.now() - 2 * DAY }), old.root);

// A field exactly 128 bytes long, where DER changes how it writes lengths.
const long = makeApple({ leafName: "x".repeat(121) });
await verifyJWS(long.sign({}), long.root);

// The wrong shape.
await refused(verifyJWS(apple.sign({}, { alg: "none" }), apple.root), "jws-algorithm");
await refused(verifyJWS(apple.sign({}, { alg: "HS256" }), apple.root), "jws-algorithm");
await refused(verifyJWS(apple.sign({}, { crit: ["x"] }), apple.root), "jws-algorithm");
await refused(verifyJWS(apple.sign({}, { x5c: undefined }), apple.root), "chain-length");
await refused(verifyJWS(apple.sign({}, { x5c: apple.chain.slice(0, 2) }), apple.root), "chain-length");
await refused(verifyJWS(apple.sign({}, { x5c: ["AAAA", ...apple.chain.slice(1)] }), apple.root), "certificate-shape");
// A certificate cut short or with bytes added anywhere is refused, never misread.
const leafBytes = Buffer.from(apple.chain[0], "base64");
for (let n = 0; n < leafBytes.length; n += 7) {
  const cut = leafBytes.subarray(0, n), flipped = Buffer.from(leafBytes);
  flipped[n] ^= 1;
  for (const bad of [cut, flipped, Buffer.concat([leafBytes, cut, Buffer.from([0])])]) {
    await assert.rejects(verifyJWS(apple.sign({}, { x5c: [bad.toString("base64"), ...apple.chain.slice(1)] }), apple.root));
  }
}
await refused(verifyJWS(apple.sign({ signedDate: undefined }), apple.root), "jws-date");
await refused(verifyJWS(apple.sign({ signedDate: Date.now() + DAY }), apple.root), "jws-date");
for (const junk of [undefined, null, {}, "", "a.b", "a.b.c.d", "a.b.c", "x".repeat(300_000)]) {
  await assert.rejects(verifyJWS(junk, apple.root), (e) => /^(jws|certificate)-(shape|unreadable)$/.test(e.code));
}

// Apple's signature, but not ours to honour.
await refused(verifyTransaction(apple.sign(transaction({ bundleId: "com.someone.else" })), apple.root), "wrong-app");
await refused(verifyTransaction(apple.sign(transaction({ environment: "Xcode" })), apple.root), "wrong-environment");
await refused(verifyTransaction(apple.sign(transaction({ environment: "constructor" })), apple.root), "wrong-environment");
await refused(verifyTransaction(apple.sign(transaction({ originalTransactionId: "1/../2" })), apple.root), "no-transaction");

const note = { notificationUUID: crypto.randomUUID(), notificationType: "TEST", data: { bundleId: BUNDLE, environment: "Sandbox" } };
await verifyNotification(apple.sign(note), apple.root);
await refused(verifyNotification(apple.sign({ ...note, data: { bundleId: "x", environment: "Sandbox" } }), apple.root), "wrong-app");
await refused(verifyNotification(apple.sign({ ...note, data: { bundleId: BUNDLE, environment: "Xcode" } }), apple.root), "wrong-environment");
await refused(verifyNotification(apple.sign(transaction()), apple.root), "wrong-app");   // a transaction is not a notification
console.log("Apple signatures: Apple's real chain passes; forged, edited, expired, wrong-app and Xcode are refused.");
