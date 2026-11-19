'use strict';
const c = require('./common.cjs');
c.safeMain(async () => {
  const write = c.writeRequested();
  const name = c.bucketName(); const file = process.env.NOM_NOM_HALAL_PREPARED;
  if (!file || !file.startsWith('/private/tmp/')) throw new Error('Set NOM_NOM_HALAL_PREPARED to the reviewed local copy.');
  const original = c.loadRecords(); const records = c.loadRecords(file);
  c.checkPrepared(original, records, name);
  console.log('Four prepared records match the originals and passed validation.');
  if (!write) { console.log('Dry run: no cloud requests or writes.'); return; }
  if (process.env.FIRESTORE_EMULATOR_HOST || process.env.STORAGE_EMULATOR_HOST) throw new Error('Emulator environment variables are not permitted for production writes.');
  const bucket = await c.checkBucket(c.storageClient(), name);
  await c.confirmObjects(bucket, original);
  const db = c.firestoreClient();
  await c.createAndVerify(db, records, async () => {
    console.log('Evidence objects match and no registry documents exist.');
    await c.confirm('CREATE FOUR HALAL RECORDS');
    c.checkPrepared(c.loadRecords(), records, name);
  });
  console.log('Four records created atomically, read back and validated.');
});
