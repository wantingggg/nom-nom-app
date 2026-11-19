'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const c = require('./common.cjs');
const now = new Date();
function fixture(id) {
  const checked = new Date(now.getTime()-60000).toISOString();
  return {schemaVersion:1, status:'active', googlePlaceId:id, matchStatus:'confirmed', authority:null, certificateReference:null,
    officialHolderName:'Fixture holder', officialPremiseName:'Fixture outlet', officialPremiseAddress:'Fixture address', branchDescriptor:'Fixture branch',
    sourceUrl:'https://www.halal.gov.my/', sourceCheckedAt:checked, certificateValidThrough:'2099-01-01',
    nextReviewAt:new Date(now.getTime()+86400000).toISOString(), placeIdLastConfirmedAt:checked,
    verificationMethod:'manual_official_directory', certificationStatusCheck:'not_explicitly_shown', certificationStatusEvidenceReference:null,
    evidenceReference:'/fake/fixture.png', reviewerId:'fixture-reviewer', reviewerAttestation:{noKnownConflictingOfficialEvidence:true, reviewerId:'fixture-reviewer', sourceCheckedAt:checked, attestedAt:checked}};
}
const originals = c.IDS.map(fixture);
test('preparation changes only the evidence reference and preserves originals', () => {
  const before = structuredClone(originals);
  const prepared = c.preparedRecords(originals, 'test-private-bucket');
  c.checkPrepared(originals, prepared, 'test-private-bucket');
  assert.deepEqual(originals, before);
  assert.ok(prepared.every(r => r.evidenceReference.startsWith('gs://test-private-bucket/')));
  prepared[0].status = 'revoked';
  assert.throws(() => c.checkPrepared(originals, prepared, 'test-private-bucket'));
});
test('invalid expired and mismatched records fail validation', () => {
  const expired = structuredClone(originals); expired[0].certificateValidThrough = '2020-01-01';
  assert.throws(() => c.validate(expired));
  const changed = c.preparedRecords(originals, 'test-private-bucket'); changed[0].googlePlaceId = 'wrong';
  assert.throws(() => c.checkPrepared(originals, changed, 'test-private-bucket'));
});
function mockDb(existing = false, tamper = false) {
  const map = new Map(); if (existing) map.set(c.IDS[0], {});
  let commits = 0, creates = 0;
  return {map, get commits(){return commits;}, get creates(){return creates;},
    collection(name){assert.equal(name,'halalOutletVerifications');return {doc:id=>({id})};},
    async getAll(...refs){return refs.map(r=>({exists:map.has(r.id),data:()=>tamper ? {} : map.get(r.id)}));},
    batch(){const writes=[];return {create(r,d){creates++;writes.push([r.id,d]);},async commit(){if(writes.some(([id])=>map.has(id)))throw Error('conflict');commits++;for(const [id,d] of writes)map.set(id,structuredClone(d));}};}};
}
test('create-only batch reads back and validates all four records', async () => {
  const db=mockDb(); const prepared=c.preparedRecords(originals,'test-private-bucket'); let approved=false;
  await c.createAndVerify(db,prepared,async()=>{approved=true;});
  assert.equal(approved,true); assert.equal(db.creates,4); assert.equal(db.commits,1);
});
test('existing record and cancellation cause no writes', async () => {
  const prepared=c.preparedRecords(originals,'test-private-bucket'); const conflict=mockDb(true);
  await assert.rejects(c.createAndVerify(conflict,prepared,async()=>{})); assert.equal(conflict.creates,0); assert.equal(conflict.commits,0);
  const cancelled=mockDb(); await assert.rejects(c.createAndVerify(cancelled,prepared,async()=>{throw Error('cancel');})); assert.equal(cancelled.creates,0); assert.equal(cancelled.commits,0);
  const raced=mockDb(); await assert.rejects(c.createAndVerify(raced,prepared,async()=>{raced.map.set(c.IDS[0],{});})); assert.equal(raced.commits,0);
});
test('read-back mismatches stop the procedure', async () => {
  const db=mockDb(false,true); await assert.rejects(c.createAndVerify(db,c.preparedRecords(originals,'test-private-bucket'),async()=>{})); assert.equal(db.commits,1);
});
test('rejects unsafe buckets and checks project and public IAM', async () => {
  const metadata = {projectNumber:'34100791186',iamConfiguration:{uniformBucketLevelAccess:{enabled:true},publicAccessPrevention:'enforced'}};
  const bucket = {getMetadata:async()=>[metadata],iam:{getPolicy:async()=>[{bindings:[]}]}};
  const storage = {bucket:()=>bucket};
  assert.equal(await c.checkBucket(storage,'test-bucket'),bucket);
  bucket.iam.getPolicy=async()=>[{bindings:[{members:['allUsers']}]}];
  await assert.rejects(c.checkBucket(storage,'test-bucket'));
  metadata.iamConfiguration.publicAccessPrevention='inherited';
  await assert.rejects(c.checkBucket(storage,'test-bucket'));
});
test('screenshot objects are create-only and compared to local bytes', async () => {
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'halal-fixture-'));
  try {
    const file=path.join(dir,'fake.png'); fs.writeFileSync(file,'fake image');
    const records=originals.map(r=>({...r,evidenceReference:file})); const stored=new Map();
    const bucket={file:key=>({async save(bytes,opts){assert.equal(opts.preconditionOpts.ifGenerationMatch,0);assert.equal(stored.has(key),false);stored.set(key,Buffer.from(bytes));},async getMetadata(){return [{md5Hash:crypto.createHash('md5').update(stored.get(key)).digest('base64')}];}})};
    await c.uploadEvidence(bucket,records); assert.equal(stored.size,4);
  } finally { fs.rmSync(dir,{recursive:true,force:true}); }
});
