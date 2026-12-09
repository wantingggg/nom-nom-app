#!/usr/bin/env node
/* Explicit, opt-in admin operation. Never used by application clients. */
const {initializeApp} = require('firebase-admin/app');
const {getFirestore} = require('firebase-admin/firestore');
const {setAssistantFeatureState} = require('../lib/group-dining/assistant-feature.js');

async function main() {
  const args = process.argv.slice(2);
  const [action, project] = args;
  const switches = args.slice(2);
  const known = new Set(['--execute', '--allow-production', `--confirm-project=${project}`, `--confirm-action=${action}`]);
  if (!['enable', 'disable'].includes(action) || !/^(demo-[a-z0-9-]+|nom-nom-cp2)$/.test(project || '') ||
      switches.some((v) => !known.has(v)) || new Set(switches).size !== switches.length) throw new Error('Invalid action, project or options.');
  const execute = switches.includes('--execute');
  const emulator = process.env.FIRESTORE_EMULATOR_HOST;
  if (project.startsWith('demo-')) {
    if (!/^127\.0\.0\.1:\d+$/.test(emulator || '') || process.env.GCLOUD_PROJECT !== project || switches.includes('--allow-production')) throw new Error('Demo projects require a matching local emulator.');
  } else {
    if (emulator || process.env.GCLOUD_PROJECT !== project || !switches.includes('--allow-production') ||
        !switches.includes(`--confirm-project=${project}`) || !switches.includes(`--confirm-action=${action}`)) throw new Error('Production requires matching GCLOUD_PROJECT, no emulator, and explicit project and action confirmations.');
  }
  if (!execute) { process.stdout.write(`Dry run: ${action} ${project}; no changes made.\n`); return; }
  const app = initializeApp({projectId: project});
  const id = await setAssistantFeatureState(getFirestore(app), action === 'enable');
  process.stdout.write(`${action}d ${project}; activationId=${id}\n`);
}
main().catch((error) => { process.stderr.write(`${error.message}\n`); process.exitCode = 1; });
