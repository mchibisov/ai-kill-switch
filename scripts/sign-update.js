#!/usr/bin/env node
'use strict';
// Writes the signed update manifest (build/dist/latest.json) for a release zip.
// Usage: node scripts/sign-update.js <key file> <zip> <version> <build> <minOS> <url> <notes.json> <out>
// notes.json: {"ru": "...", "en": "..."}. The app trusts only the signed payload, never the outer JSON.
const fs = require('node:fs');
const crypto = require('node:crypto');
const { loadPrivateKey, sign } = require('./signing/token');

const [keyFile, zip, version, build, minOS, url, notesFile, out] = process.argv.slice(2);
if (!out) { console.error('usage: sign-update.js <key> <zip> <version> <build> <minOS> <url> <notes.json> <out>'); process.exit(2); }
const data = fs.readFileSync(zip);
const notes = JSON.parse(fs.readFileSync(notesFile, 'utf8'));
if (typeof notes.ru !== 'string' || typeof notes.en !== 'string') { console.error('notes need ru and en'); process.exit(1); }
const payload = {
  t: 'update', version, build, url, minOS,
  sha256: crypto.createHash('sha256').update(data).digest('hex'),
  size: data.length, notes: { ru: notes.ru, en: notes.en },
  iat: Math.floor(Date.now() / 1000),
};
const token = sign(loadPrivateKey(fs.readFileSync(keyFile, 'utf8')), payload);
fs.writeFileSync(out, JSON.stringify({ manifest: token }) + '\n');
console.log(out);
