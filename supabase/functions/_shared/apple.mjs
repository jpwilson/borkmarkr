// Talking to Apple about purchases: is this really signed by Apple, and what
// does Apple say about the purchase right now?
//
// Two separate questions. A signature only proves that Apple once said
// something (a refunded purchase keeps its valid signature for ever), so
// nothing here grants Pro from a signature alone: `currentState` asks the App
// Store Server API, and that answer is what gets saved.
//
// No library. Apple's own needs X509Certificate.verify and .raw, which Supabase's
// runtime does not have, and the certificate reader it leans on (jsrsasign) is no
// longer maintained. Every signature is checked with the runtime's own WebCrypto,
// and a certificate's contents are read only after its signature has been checked
// back to Apple's root. So the small reader below only ever interprets bytes
// Apple wrote.
//
// Errors carry a short `code`. Log the code, never the message body, a token,
// a key or a transaction.

export const BUNDLE_ID = "com.jpwilson.borkmarkr";
export const PLANS = {
  "com.jpwilson.borkmarkr.pro.monthly": "monthly",
  "com.jpwilson.borkmarkr.pro.yearly": "yearly",
  "com.jpwilson.borkmarkr.pro.lifetime": "lifetime",
};

// Apple Root CA - G3, from macOS's own certificate store, valid to 30 April 2039.
// SHA-256 63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179
export const APPLE_ROOT_CA_G3 =
  "MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==";

const HOSTS = {
  Production: "https://api.storekit.apple.com",
  Sandbox: "https://api.storekit-sandbox.apple.com",
};
// What a certificate is for, as the bytes of its extension's object id.
const SIGNS_APP_STORE_DATA = "2a864886f76364060b01";   // 1.2.840.113635.100.6.11.1
const APPLE_WWDR = "2a864886f76364060201";             // 1.2.840.113635.100.6.2.1
const BASIC_CONSTRAINTS = "551d13";                    // 2.5.29.19
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const MAX_JWS = 200_000;
const SKEW_MS = 5 * 60_000;
const TIMEOUT_MS = 10_000;

export class AppleError extends Error {
  /** `cause` is set when a person has to fix something (see apple-alert.mjs). */
  constructor(code, cause = null) { super(code); this.code = code; this.cause = cause; }
}
const refuse = (code) => { throw new AppleError(code); };
const need = (ok, code) => ok || refuse(code);

// ── Bytes ─────────────────────────────────────────────────────────────────
const utf8 = new TextEncoder();
const fromBase64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const fromBase64url = (s) => fromBase64(s.replace(/-/g, "+").replace(/_/g, "/"));
const toBase64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const toHex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");

// ── Certificates (X.509, RFC 5280) ────────────────────────────────────────
const CURVES = {
  "2a8648ce3d030107": { namedCurve: "P-256", hash: "SHA-256", size: 32 },
  "2b81040022": { namedCurve: "P-384", hash: "SHA-384", size: 48 },
};

/** The DER items laid end to end in `bytes`: {tag, body, whole}. */
function items(bytes) {
  const found = [];
  for (let at = 0; at < bytes.length;) {
    let start = at + 2, size = bytes[at + 1];
    if (size >= 0x80) {
      const digits = size - 0x80;
      need(digits >= 1 && digits <= 3, "certificate-shape");
      size = bytes.slice(start, start += digits).reduce((n, b) => n * 256 + b, 0);
    }
    need(start + size <= bytes.length, "certificate-shape");   // false for a missing size too
    found.push({ tag: bytes[at], body: bytes.slice(start, start + size), whole: bytes.slice(at, start + size) });
    at = start + size;
  }
  return found;
}

/** The two halves that matter before anything is trusted: what was signed, and the signature. */
function open(base64) {
  const outer = items(fromBase64(base64));
  const inner = items(outer[0].body);
  const [contents, algorithm, signature] = inner;
  need(outer.length === 1 && outer[0].tag === 0x30 && inner.length === 3 && signature.tag === 3 && signature.body[0] === 0, "certificate-shape");
  return { contents, algorithm: toHex(algorithm.whole), signature: signature.body.slice(1) };
}

/** What a certificate says. Only for one already known to be genuine. */
function read({ contents, algorithm }) {
  const fields = items(contents.body);
  if (fields[0].tag === 0xa0) fields.shift();   // version
  const [, signedWith, issuer, dates, subject, key] = fields;
  need(toHex(signedWith.whole) === algorithm, "certificate-shape");
  const block = fields.find((f) => f.tag === 0xa3);
  const extensions = new Map((block ? items(items(block.body)[0].body) : []).map(({ body }) => {
    const parts = items(body);   // id, perhaps "critical", value
    return [toHex(parts[0].body), parts.at(-1).body];
  }));
  const limits = extensions.get(BASIC_CONSTRAINTS);
  const ca = limits && items(items(limits)[0].body)[0];
  return {
    issuer: toHex(issuer.whole),
    subject: toHex(subject.whole),
    dates: items(dates.body).map(time),
    key: key.whole,
    curve: CURVES[toHex(items(items(key.body)[0].body)[1].body)] ?? refuse("certificate-curve"),
    isCA: ca?.tag === 1 && ca.body[0] !== 0,
    isFor: (purpose) => extensions.has(purpose),
  };
}

/** UTCTime (two-digit year) or GeneralizedTime, in milliseconds. */
function time({ tag, body }) {
  const text = new TextDecoder().decode(body);
  const full = tag === 0x17 ? (Number(text.slice(0, 2)) < 50 ? "20" : "19") + text : text;
  return Date.parse(full.replace(/^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/, "$1-$2-$3T$4:$5:$6Z"));
}

/** A certificate holds its signature as two DER integers; WebCrypto wants them side by side. */
function joined(signature, size) {
  const out = new Uint8Array(size * 2);
  const [outer, extra] = items(signature);
  const pair = items(outer.body);
  need(!extra && outer.tag === 0x30 && pair.length === 2 && pair.every((n) => n.tag === 2), "certificate-shape");
  pair.forEach(({ body }, i) => {
    const digits = body.slice(body.findIndex((b) => b !== 0));
    need(digits.length <= size, "certificate-shape");
    out.set(digits, size * (i + 1) - digits.length);
  });
  return out;
}

const publicKey = ({ key, curve }) =>
  crypto.subtle.importKey("spki", key, { name: "ECDSA", namedCurve: curve.namedCurve }, true, ["verify"]);

/** What `base64` says, once `issuer` is shown to have signed it. */
async function issued(base64, issuer, code) {
  const cert = open(base64);
  const { hash, size } = issuer.curve;
  need(await crypto.subtle.verify({ name: "ECDSA", hash }, await publicKey(issuer), joined(cert.signature, size), cert.contents.whole), code);
  const said = read(cert);
  need(said.issuer === issuer.subject, code);
  return said;
}

/** The key that signs App Store data, if this chain leads to Apple's root and was in date `at`. */
export async function signingKey(chain, at, root = APPLE_ROOT_CA_G3) {
  need(Array.isArray(chain) && chain.length === 3 && chain.every((c) => typeof c === "string"), "chain-length");
  need(toHex(fromBase64(chain[2])) === toHex(fromBase64(root)), "chain-root");
  const top = read(open(root));
  const middle = await issued(chain[1], top, "chain-intermediate");
  need(middle.isCA && middle.isFor(APPLE_WWDR), "chain-purpose");
  const leaf = await issued(chain[0], middle, "chain-leaf");
  need(!leaf.isCA && leaf.isFor(SIGNS_APP_STORE_DATA), "chain-purpose");
  // Written so that a date that can't be read (NaN) fails too.
  need([leaf, middle, top].every(({ dates: [from, until] }) => from <= at + SKEW_MS && until >= at - SKEW_MS), "chain-date");
  need(leaf.curve.namedCurve === "P-256", "certificate-curve");
  return publicKey(leaf);
}

// ── Signed data ───────────────────────────────────────────────────────────
/** What Apple signed, or an AppleError. `root` is only ever passed by tests. */
export async function verifyJWS(jws, root = APPLE_ROOT_CA_G3) {
  try {
    need(typeof jws === "string" && jws.length <= MAX_JWS, "jws-shape");
    const parts = jws.split(".");
    need(parts.length === 3 && parts.every((p) => /^[A-Za-z0-9_-]+$/.test(p)), "jws-shape");
    const [header, payload] = parts.slice(0, 2).map((p) => JSON.parse(new TextDecoder().decode(fromBase64url(p))));
    need(header?.alg === "ES256" && header.crit === undefined, "jws-algorithm");
    need(Number.isFinite(payload?.signedDate) && payload.signedDate <= Date.now() + SKEW_MS, "jws-date");
    const key = await signingKey(header.x5c, payload.signedDate, root);
    const signature = fromBase64url(parts[2]);
    need(signature.length === 64 &&
      await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, signature, utf8.encode(`${parts[0]}.${parts[1]}`)),
    "jws-signature");
    return payload;
  } catch (error) {
    throw error instanceof AppleError ? error : new AppleError("jws-unreadable");
  }
}

/** One of our own transactions, real or sandbox. */
export async function verifyTransaction(jws, root) {
  const tx = await verifyJWS(jws, root);
  need(tx.bundleId === BUNDLE_ID, "wrong-app");
  need(Object.hasOwn(HOSTS, tx.environment), "wrong-environment");
  need(/^\d{1,40}$/.test(tx.originalTransactionId ?? ""), "no-transaction");
  return tx;
}

/** One of our own notifications. Only `data` describes a purchase; the others are someone else's news. */
export async function verifyNotification(signedPayload, root) {
  const note = await verifyJWS(signedPayload, root);
  const about = note.data ?? note.summary ?? note.appData ?? note.unclaimInfo ?? note.externalPurchaseToken;
  need(about?.bundleId === BUNDLE_ID, "wrong-app");
  need(!note.data || Object.hasOwn(HOSTS, note.data.environment), "wrong-environment");
  need(UUID.test(note.notificationUUID ?? ""), "no-notification-id");
  return note;
}

/** A notification's own id, NOT verified: good only for skipping one already dealt with. */
export function unverifiedId(signedPayload) {
  try {
    const id = JSON.parse(new TextDecoder().decode(fromBase64url(signedPayload.split(".")[1]))).notificationUUID;
    return UUID.test(id) ? id.toLowerCase() : null;
  } catch { return null; }
}

// ── The App Store Server API ──────────────────────────────────────────────
/** The .p8 as pasted, with its line breaks kept, lost or written as \n. */
const privateKey = (pem) =>
  crypto.subtle.importKey("pkcs8", fromBase64(pem.replace(/-----[A-Z ]+-----/g, "").replace(/\\n|\s/g, "")),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);

async function apiToken() {
  const [pem, kid, iss] = ["APPLE_IAP_KEY", "APPLE_IAP_KEY_ID", "APPLE_IAP_ISSUER_ID"].map((n) => Deno.env.get(n)?.trim());
  if (!pem || !kid || !iss) throw new AppleError("apple-secrets-missing", "key");
  const iat = Math.floor(Date.now() / 1000);
  const text = [{ alg: "ES256", kid, typ: "JWT" }, { iss, iat, exp: iat + 300, aud: "appstoreconnect-v1", bid: BUNDLE_ID }]
    .map((part) => toBase64url(utf8.encode(JSON.stringify(part)))).join(".");
  let key;
  try { key = await privateKey(pem); } catch { throw new AppleError("apple-key-unreadable", "key"); }
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8.encode(text));
  return `${text}.${toBase64url(new Uint8Array(signature))}`;
}

/** One call, tried twice when the trouble looks passing. */
export async function callApple(environment, path, { method = "GET", body } = {}) {
  for (let attempt = 1; ; attempt++) {
    let res = null;
    const token = await apiToken();
    try {
      res = await fetch(HOSTS[environment] + path, {
        method,
        headers: { Authorization: `Bearer ${token}`, ...(body ? { "Content-Type": "application/json" } : {}) },
        body: body && JSON.stringify(body),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      if (res.ok) return await res.json();
    } catch { res = null; }
    if (attempt === 1 && (!res || res.status >= 500)) continue;
    if (!res) throw new AppleError("apple-unreachable");
    if (res.status === 401) throw new AppleError("apple-401", "key");
    const reason = (await res.json().catch(() => null))?.errorCode;
    throw new AppleError(`apple-${res.status}${Number.isInteger(reason) ? `-${reason}` : ""}`);
  }
}

const when = (ms) => Number.isFinite(ms) ? new Date(ms).toISOString() : null;

/** What we need to know to save a purchase: enough to ask Apple about it later. */
export function purchaseOf(tx) {
  // A product this file doesn't know is our mistake, not the buyer's.
  if (!Object.hasOwn(PLANS, tx.productId)) throw new AppleError("unknown-product", "product");
  return {
    environment: tx.environment,
    original_transaction_id: tx.originalTransactionId,
    product_id: tx.productId,
    plan: PLANS[tx.productId],
    app_account_token: UUID.test(tx.appAccountToken ?? "") ? tx.appAccountToken : null,
  };
}

/** Anything odd in an answer we fetched from Apple ourselves needs a person. */
async function fromApple(jws, root, purchase) {
  let tx;
  try { tx = await verifyTransaction(jws, root); } catch (e) { throw new AppleError(`answer-${e.code}`, "certificate"); }
  need(tx.originalTransactionId === purchase.original_transaction_id && tx.environment === purchase.environment, "answer-mismatch");
  return tx;
}

/** Ask Apple how a purchase stands now. This, and nothing else, is what makes someone Pro. */
export async function currentState(purchase, root) {
  const { environment, original_transaction_id: id, plan } = purchase;
  const checked_at = new Date().toISOString();
  if (plan === "lifetime") {
    const { signedTransactionInfo } = await callApple(environment, `/inApps/v1/transactions/${id}`);
    const tx = await fromApple(signedTransactionInfo, root, purchase);
    return { ...purchaseOf(tx), checked_at, expires_at: null, grace_until: null, auto_renew: null, revoked_at: when(tx.revocationDate) };
  }
  const { data } = await callApple(environment, `/inApps/v1/subscriptions/${id}`);
  const item = (data ?? []).flatMap((group) => group.lastTransactions ?? []).find((t) => t.originalTransactionId === id);
  need(item, "answer-empty");
  const tx = await fromApple(item.signedTransactionInfo, root, purchase);
  need(Number.isFinite(tx.expiresDate), "answer-no-expiry");
  // If this can't be trusted, keep the answer we had rather than guess.
  const renewal = item.signedRenewalInfo
    ? await verifyJWS(item.signedRenewalInfo, root).catch((e) => { throw new AppleError(`answer-${e.code}`, "certificate"); })
    : null;
  need(item.status !== 4 || Number.isFinite(renewal?.gracePeriodExpiresDate), "answer-no-grace");
  return {
    ...purchaseOf(tx),
    checked_at,
    expires_at: when(tx.expiresDate),
    // Status: 1 active, 2 expired, 3 retrying the card, 4 in grace, 5 revoked.
    grace_until: item.status === 4 ? when(renewal.gracePeriodExpiresDate) : null,
    auto_renew: renewal ? renewal.autoRenewStatus === 1 : null,
    revoked_at: item.status === 5 ? when(tx.revocationDate) ?? checked_at : null,
  };
}
