'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const readline = require('node:readline/promises');
const {createRequire} = require('node:module');
const root = path.resolve(__dirname, '../..');
const functionsRequire = createRequire(path.join(root, 'functions/package.json'));
const PROJECT = 'nom-nom-cp2';
const PROJECT_NUMBER = '34100791186';
const IDS = Object.freeze([
  'ChIJI0lsn4dMzDERlxfr4JO08FI', 'ChIJ4QW-codMzDER3HVS62qu2yQ',
  'ChIJBSbOhLRNzDER5fsW9mptbdc', 'ChIJrS5ruZBNzDERlm7DwwSLbZM',
]);
const originalPath = path.join(root, 'functions/data/halal-verification-pending.json');

function bucketName(value = process.env.NOM_NOM_HALAL_BUCKET) {
  if (typeof value !== 'string' || !/^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$/.test(value) || value.includes('..')) throw new Error('Set NOM_NOM_HALAL_BUCKET to the dedicated bucket name.');
  return value;
}
function evidenceRef(bucket, id) { return `gs://${bucket}/halal-directory/${id}/directory-screenshot.png`; }
function loadRecords(file = originalPath) {
  const records = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (!Array.isArray(records) || records.length !== IDS.length || new Set(records.map(r => r.googlePlaceId)).size !== IDS.length || records.some(r => !IDS.includes(r.googlePlaceId))) throw new Error('Dataset does not contain exactly the four approved Place IDs.');
  return records;
}
function validate(records, now = new Date()) {
  const {validateOfficialHalalVerification} = functionsRequire('./lib/recommendation/halal-verification.js');
  for (const record of records) if (!validateOfficialHalalVerification(record.googlePlaceId, record, now)) throw new Error('A record failed the official evidence validator. Refresh or review it before proceeding.');
}
function preparedRecords(records, bucket) { return records.map(r => ({...r, evidenceReference: evidenceRef(bucket, r.googlePlaceId)})); }
function checkPrepared(original, prepared, bucket) {
  const expected = preparedRecords(original, bucket);
  const {isDeepStrictEqual} = require('node:util');
  for (const item of expected) if (!isDeepStrictEqual(item, prepared.find(r => r.googlePlaceId === item.googlePlaceId))) throw new Error('Prepared record differs from the original beyond the permitted evidence reference.');
  validate(original); validate(prepared);
}
function fileHash(filename) {
  const bytes = fs.readFileSync(filename);
  return {md5: crypto.createHash('md5').update(bytes).digest('base64'), sha256: crypto.createHash('sha256').update(bytes).digest('hex')};
}
async function confirm(phrase) {
  if (!process.stdin.isTTY || !process.stdout.isTTY) throw new Error('Interactive terminal required for write confirmation.');
  const rl = readline.createInterface({input:process.stdin, output:process.stdout});
  try { if ((await rl.question(`Type ${phrase} to continue: `)).trim() !== phrase) throw new Error('Cancelled; no further writes.'); } finally { rl.close(); }
}
function writeRequested() { const args = process.argv.slice(2); if (args.some(a => a !== '--write')) throw new Error('Only --write is supported.'); return args.includes('--write'); }
function storageClient() { const {Storage} = functionsRequire('@google-cloud/storage'); return new Storage({projectId:PROJECT}); }
function firestoreClient() { const {Firestore} = functionsRequire('@google-cloud/firestore'); return new Firestore({projectId:PROJECT}); }
async function checkBucket(storage, bucket) {
  const ref = storage.bucket(bucket); const [meta] = await ref.getMetadata();
  if (String(meta.projectNumber) !== PROJECT_NUMBER || meta.iamConfiguration?.uniformBucketLevelAccess?.enabled !== true || meta.iamConfiguration?.publicAccessPrevention !== 'enforced') throw new Error('Bucket project or required private settings could not be verified.');
  const [policy] = await ref.iam.getPolicy({requestedPolicyVersion: 3});
  if ((policy.bindings || []).some(b => (b.members || []).some(m => m === 'allUsers' || m === 'allAuthenticatedUsers'))) throw new Error('Bucket IAM includes public principals.');
  return ref;
}
async function confirmObjects(bucket, originals) {
  for (const r of originals) {
    const [metadata] = await bucket.file(`halal-directory/${r.googlePlaceId}/directory-screenshot.png`).getMetadata();
    if (!metadata.md5Hash || metadata.md5Hash !== fileHash(r.evidenceReference).md5) throw new Error('Evidence object is missing or does not match its local screenshot.');
  }
}
async function uploadEvidence(bucket, records, onUploaded = () => {}) {
  for (const record of records) {
    const bytes = fs.readFileSync(record.evidenceReference);
    await bucket.file(`halal-directory/${record.googlePlaceId}/directory-screenshot.png`).save(bytes, {
      resumable:false, contentType:'image/png', preconditionOpts:{ifGenerationMatch:0},
    });
    onUploaded();
  }
  await confirmObjects(bucket, records);
}
async function createAndVerify(db, records, beforeCommit) {
  const {isDeepStrictEqual} = require('node:util');
  const refs = records.map(r => db.collection('halalOutletVerifications').doc(r.googlePlaceId));
  if ((await db.getAll(...refs)).some(s => s.exists)) throw new Error('A registry document already exists; no writes made.');
  await beforeCommit();
  const batch = db.batch(); records.forEach((r, i) => batch.create(refs[i], r));
  await batch.commit();
  const readback = await db.getAll(...refs);
  if (readback.some((s, i) => !s.exists || !isDeepStrictEqual(s.data(), records[i]))) throw new Error('Read-back comparison failed; investigate before deployment.');
  validate(readback.map(s => s.data()));
}
function safeMain(main) { main().catch(() => { console.error('Operation stopped. Check the documented prerequisites and permissions; no sensitive details were printed.'); process.exitCode = 1; }); }
module.exports = {PROJECT, IDS, originalPath, bucketName, evidenceRef, loadRecords, validate, preparedRecords, checkPrepared, fileHash, confirm, writeRequested, storageClient, firestoreClient, checkBucket, confirmObjects, uploadEvidence, createAndVerify, safeMain};
