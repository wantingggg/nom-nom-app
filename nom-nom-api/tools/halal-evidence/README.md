# Private Halal evidence: local preparation

These tools do not create buckets, change IAM, deploy, or write unless `--write` is supplied and an interactive confirmation is entered. They are outside the Functions source directory. Their only permitted project is `nom-nom-cp2`, and their allowlist is the four reviewed Place IDs. They use the existing Functions dependencies and compiled validator, not Flutter.

## Before any cloud action

Obtain separate approval for bucket creation, screenshot upload and Firestore upload. Choose a globally unique dedicated bucket in `nom-nom-cp2` (project number `34100791186`), appropriate location, Standard storage, uniform bucket-level access and enforced public access prevention. Restrict admin IAM, inspect inherited project/folder/organization IAM as well as bucket IAM, enable appropriate audit/backup protections, and avoid public URLs. The scripts verify project number, both bucket settings and bucket-level public principals, but **cannot prove inherited IAM is least-privilege or prevent later policy changes**. The current project Editor binding is broad. Ensure only authorized administrators can access this bucket. Do not expose references or prepared JSON.

Use Application Default Credentials with authorized administrative access. Firebase CLI login alone is not ADC. One option, after installing the Google Cloud CLI and obtaining approval, is `gcloud auth application-default login`; follow Google account prompts. No service-account key needs to be downloaded. Use an identity with permission to inspect the bucket and its IAM, create/read objects, and create/read the four Firestore documents. Do not commit ADC files. The tools explicitly set the project, and check the bucket project number, but the operator must verify the credential identity and project in the console.

From `nom-nom-api`, build the validator and set names locally:

```sh
cd /Users/angelleong/nom-nom-app/nom-nom-api
npm --prefix functions run build
export NOM_NOM_HALAL_BUCKET='<approved-dedicated-bucket-name>'
export NOM_NOM_HALAL_PREPARED='/private/tmp/nom-nom-halal-upload.json'
```

The temp JSON contains reviewer information. Keep it private and remove it securely when no longer needed; `/private/tmp` is not durable evidence storage. Never share terminal output from inspecting this file. Choose a fresh output filename: the tool refuses to overwrite any existing file.

## Local dry runs and review

```sh
node --test tools/halal-evidence/common.test.cjs
node tools/halal-evidence/upload-screenshots.cjs
node tools/halal-evidence/prepare-records.cjs
```

Dry runs do not contact Google Cloud. To create the reviewed local copy, run `node tools/halal-evidence/prepare-records.cjs --write`, then type `SAVE PREPARED RECORDS`. The output is owner-readable/writable only, and original evidence records are not changed. Privately review that the exact outlets, sources, attestations, dates and new object references are correct. The program also compares every field against the original and validates all four records.

## Future writes: separate approval required

1. Once the dedicated bucket exists and its full IAM has been manually reviewed, run `node tools/halal-evidence/upload-screenshots.cjs --write`. After the preflight, type `UPLOAD FOUR SCREENSHOTS` only if approved. Each object is create-only and then checked against the source MD5. Uploads are **not atomic**: if interrupted, some objects may exist. Stop; inspect the four exact objects and their generation numbers privately. Do not rerun blindly or overwrite. Resolve partial state only with separate approval.
2. Run `node tools/halal-evidence/upload-firestore.cjs` for a local dry run after the copy exists. It makes no cloud requests. Following separate approval, run `node tools/halal-evidence/upload-firestore.cjs --write`, and type `CREATE FOUR HALAL RECORDS`. This checks bucket settings, screenshot MD5, validation and document absence; it then creates four documents in one atomic create-only batch and compares and validates their read-back. A duplicate or race fails the batch rather than overwriting.
3. If commit succeeds but read-back fails, **do not rerun**. Privately inspect all four exact IDs and compare the uploaded fields and document update times. Do not deploy until the discrepancy is resolved.

An object reference is a `gs://` URI, not a download URL. The runtime validator currently treats the evidence reference as a nonempty string; it does not fetch the object. The upload check therefore checks existence and MD5 before creating records, but later deletion or replacement requires separate monitoring and review.

## Rollback (manual, separate approval)

Record the four created document IDs, commit time and read-back update times without sharing evidence metadata. If rollback is needed, stop deployment and use an authenticated administrator to inspect only those IDs. Prefer setting the affected record status to `revoked` using an update-time precondition, so validation fails and the audit record remains; alternatively delete only documents proven to have been created by this operation, with matching update-time preconditions and explicit approval. Never run a collection-wide delete. If the precondition fails, stop and review concurrent changes. A rollback after deployment may require already displayed recommendations to be refreshed; verify both callables and the user-facing behavior. For uploaded screenshots, preserve evidence until the rollback/audit decision is made; any later object deletion must use the exact object generation and separate approval.

## Cost and limitations

Uploads incur Cloud Storage storage and operations, and Firestore document reads/writes; live recommendations later add registry reads. Costs depend on location, storage class, usage, billing and retention. There are no cloud charges from the local dry runs. Four objects are uploaded sequentially; batch document writes are atomic, but Storage and Firestore are not one transaction. The validator does not independently prove current certification or check the official directory. Recheck validity and access before every actual upload.
