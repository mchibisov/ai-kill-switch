#!/usr/bin/env node
'use strict';
// Makes an Ed25519 signing key pair (the update key, or a throwaway one for tests).
// Usage: node scripts/signing/keygen.js <private key file>
// Writes the private key (base64 PKCS#8, mode 600) to the file, never to stdout, and prints
// the raw public key (for app/UpdateKey.txt). Keep the private key backed up; never commit it.
const crypto = require('node:crypto');
const fs = require('node:fs');
const { rawPublicKey } = require('./token');

const out = process.argv[2];
if (!out) { console.error('usage: node scripts/signing/keygen.js <private key file>'); process.exit(2); }
if (fs.existsSync(out)) { console.error(`${out} exists; refusing to overwrite`); process.exit(1); }
const { privateKey } = crypto.generateKeyPairSync('ed25519');
fs.writeFileSync(out, privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64') + '\n', { mode: 0o600 });
console.log(rawPublicKey(privateKey));
