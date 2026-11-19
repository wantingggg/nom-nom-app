'use strict';
const c = require('./common.cjs');
c.safeMain(async () => {
  const write = c.writeRequested();
  const name = c.bucketName(); const records = c.loadRecords(); c.validate(records);
  for (const record of records) c.fileHash(record.evidenceReference);
  console.log('Four source screenshots and evidence records validated.');
  if (!write) { console.log('Dry run: no cloud requests or writes.'); return; }
  if (process.env.STORAGE_EMULATOR_HOST) throw new Error('Storage emulator is not permitted for a production write.');
  const bucket = await c.checkBucket(c.storageClient(), name);
  for (const record of records) {
    const [exists] = await bucket.file(`halal-directory/${record.googlePlaceId}/directory-screenshot.png`).exists();
    if (exists) throw new Error('An evidence object already exists; review before proceeding.');
  }
  console.log('Bucket project, privacy settings and object absence verified.');
  await c.confirm('UPLOAD FOUR SCREENSHOTS');
  c.validate(c.loadRecords());
  await c.uploadEvidence(bucket, records, () => {
    console.log('One create-only evidence upload completed.');
  });
  console.log('All four uploaded objects match their local screenshots.');
});
