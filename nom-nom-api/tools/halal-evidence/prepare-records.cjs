'use strict';
const fs = require('node:fs');
const path = require('node:path');
const c = require('./common.cjs');
c.safeMain(async () => {
  const write = c.writeRequested();
  const bucket = c.bucketName();
  const original = c.loadRecords(); c.validate(original);
  const prepared = c.preparedRecords(original, bucket);
  c.checkPrepared(original, prepared, bucket);
  console.log('Four records validated. Only evidence references will change.');
  if (!write) { console.log('Dry run: no file created.'); return; }
  const output = process.env.NOM_NOM_HALAL_PREPARED;
  if (!output || !path.isAbsolute(output) || !path.resolve(output).startsWith('/private/tmp/')) throw new Error('NOM_NOM_HALAL_PREPARED must be an absolute path under /private/tmp.');
  await c.confirm('SAVE PREPARED RECORDS');
  fs.writeFileSync(output, JSON.stringify(prepared, null, 2) + '\n', {flag:'wx', mode:0o600});
  console.log('Prepared local copy saved with owner-only permissions. Original records unchanged.');
});
