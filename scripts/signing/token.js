'use strict';
// Signed tokens: base64url(payload JSON) + "." + base64url(Ed25519 signature of those payload bytes).
// The app verifies them offline with the public key built into it (app/Updater.swift).
// Payload: { a: "ai-kill-switch", v: 1, t: "update", ... } (times in seconds).
const crypto = require('node:crypto');

const AUDIENCE = 'ai-kill-switch';

/// From base64 PKCS#8 DER (what keygen.js writes) or a PEM.
function loadPrivateKey(text) {
  const t = String(text || '').trim();
  if (!t) throw new Error('private key is empty');
  const key = t.startsWith('-----')
    ? crypto.createPrivateKey(t)
    : crypto.createPrivateKey({ key: Buffer.from(t, 'base64'), format: 'der', type: 'pkcs8' });
  if (key.asymmetricKeyType !== 'ed25519') throw new Error('private key is not Ed25519');
  return key;
}

/// Raw 32-byte public key, base64: the form the Swift side embeds.
function rawPublicKey(privateKey) {
  const spki = crypto.createPublicKey(privateKey).export({ format: 'der', type: 'spki' });
  return spki.subarray(spki.length - 32).toString('base64');
}

function publicKeyFromRaw(b64) {
  const raw = Buffer.from(b64, 'base64');
  if (raw.length !== 32) throw new Error('public key must be 32 bytes');
  const prefix = Buffer.from('302a300506032b6570032100', 'hex');
  return crypto.createPublicKey({ key: Buffer.concat([prefix, raw]), format: 'der', type: 'spki' });
}

function sign(privateKey, payload) {
  const body = Buffer.from(JSON.stringify({ a: AUDIENCE, v: 1, ...payload }));
  const sig = crypto.sign(null, body, privateKey);
  return body.toString('base64url') + '.' + sig.toString('base64url');
}

/// Returns the payload if the signature is good, else null.
function verify(publicKey, token) {
  if (typeof token !== 'string' || token.length > 2048) return null;
  const [b, s, extra] = token.split('.');
  if (!b || !s || extra !== undefined) return null;
  const body = Buffer.from(b, 'base64url'), sig = Buffer.from(s, 'base64url');
  if (sig.length !== 64 || !crypto.verify(null, body, publicKey, sig)) return null;
  try {
    const p = JSON.parse(body.toString('utf8'));
    return p && p.a === AUDIENCE && p.v === 1 ? p : null;
  } catch { return null; }
}

module.exports = { loadPrivateKey, rawPublicKey, publicKeyFromRaw, sign, verify, AUDIENCE };
