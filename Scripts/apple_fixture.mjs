// A stand-in for Apple, for the Pro tests: certificate chains like Apple's, made
// here with Node's own crypto so they don't lean on the library under test.
import { Buffer } from "node:buffer";
import crypto from "node:crypto";

const oidBytes = (oid) => {
  const [a, b, ...rest] = oid.split(".").map(Number);
  return Buffer.from([a * 40 + b, ...rest.flatMap((n) => {
    const out = [n & 127];
    for (n = Math.floor(n / 128); n; n = Math.floor(n / 128)) out.unshift((n & 127) | 128);
    return out;
  })]);
};
const der = (tag, ...parts) => {
  const body = Buffer.concat(parts);
  const n = body.length;
  const size = n < 128 ? [n] : n < 256 ? [0x81, n] : [0x82, n >> 8, n & 255];
  return Buffer.concat([Buffer.from([tag, ...size]), body]);
};
const seq = (...p) => der(0x30, ...p);
const oid = (o) => der(6, oidBytes(o));
const name = (cn) => seq(der(0x31, seq(oid("2.5.4.3"), der(0x0c, Buffer.from(cn)))));
const time = (ms) => der(0x18, Buffer.from(new Date(ms).toISOString().replace(/[-:T]|\.\d+/g, "")));
const extension = (id, value, critical) => seq(oid(id), ...(critical ? [der(1, Buffer.from([255]))] : []), der(4, value));
const ECDSA_SHA384 = seq(oid("1.2.840.10045.4.3.3"));

export const LEAF_OID = "1.2.840.113635.100.6.11.1";
export const MIDDLE_OID = "1.2.840.113635.100.6.2.1";
export const DAY = 86_400_000;
const pair = (namedCurve) => crypto.generateKeyPairSync("ec", { namedCurve });

let serial = 1;
function certificate({ subject, issuer, key, signer, ca, purpose, from = Date.now() - 400 * DAY, until = Date.now() + 400 * DAY }) {
  const extensions = [
    extension("2.5.29.19", ca ? seq(der(1, Buffer.from([255]))) : seq(), true),
    ...(purpose ? [extension(purpose, der(5))] : []),
  ];
  const tbs = seq(der(0xa0, der(2, Buffer.from([2]))), der(2, Buffer.from([serial++])), ECDSA_SHA384, name(issuer),
    seq(time(from), time(until)), name(subject), key.publicKey.export({ type: "spki", format: "der" }), der(0xa3, seq(...extensions)));
  return seq(tbs, ECDSA_SHA384, der(3, Buffer.from([0]), crypto.sign("sha384", tbs, signer.privateKey))).toString("base64");
}

/** A P-256 signature as JWS wants it. (Deno's crypto.sign ignores dsaEncoding.) */
function raw(signature) {
  const r = signature.subarray(4, 4 + signature[3]), s = signature.subarray(6 + signature[3]);
  return Buffer.concat([r, s].map((n) => Buffer.concat([Buffer.alloc(32), n]).subarray(-32)));
}

/** A whole chain and a function that signs with it. Every option breaks one thing. */
export function makeApple({ leafOID = LEAF_OID, middleOID = MIDDLE_OID, middleCA = true, leafUntil, leafSigner, leafIssuer, leafName = "Signer" } = {}) {
  const [top, middle, leaf] = [pair("P-384"), pair("P-384"), pair("P-256")];
  const root = certificate({ subject: "Root", issuer: "Root", key: top, signer: top, ca: true });
  const chain = [
    certificate({ subject: leafName, issuer: leafIssuer ?? "Middle", key: leaf, signer: leafSigner ?? middle, ca: false, purpose: leafOID, until: leafUntil }),
    certificate({ subject: "Middle", issuer: "Root", key: middle, signer: top, ca: middleCA, purpose: middleOID }),
    root,
  ];
  const sign = (payload, header = {}) => {
    const text = [{ alg: "ES256", x5c: chain, ...header }, { signedDate: Date.now(), ...payload }]
      .map((p) => Buffer.from(JSON.stringify(p)).toString("base64url")).join(".");
    return `${text}.${raw(crypto.sign("sha256", Buffer.from(text), leaf.privateKey)).toString("base64url")}`;
  };
  return { root, chain, sign };
}

export const BUNDLE = "com.jpwilson.borkmarkr";
export const transaction = (over = {}) => ({
  bundleId: BUNDLE, environment: "Production", transactionId: "1001", originalTransactionId: "1001",
  productId: `${BUNDLE}.pro.monthly`, type: "Auto-Renewable Subscription", purchaseDate: Date.now() - DAY,
  expiresDate: Date.now() + 29 * DAY, ...over,
});
