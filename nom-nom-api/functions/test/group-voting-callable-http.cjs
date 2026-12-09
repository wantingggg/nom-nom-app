const assert = require('node:assert/strict');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore, Timestamp} = require('firebase-admin/firestore');
if (process.env.LOCAL_PLACES_FIXTURE !== 'true' || process.env.FIRESTORE_EMULATOR_HOST !== '127.0.0.1:18285' || process.env.GCLOUD_PROJECT !== 'demo-nomnom-group-phase1') throw new Error('Requires the isolated local demo emulators.');
const project = 'demo-nomnom-group-phase1';
initializeApp({projectId: project});
const db = getFirestore();
const base = `http://127.0.0.1:15001/${project}/asia-southeast1/groupVotingV1`;
async function signup(email) { const r = await fetch('http://127.0.0.1:19099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake', {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email,password:'password123',returnSecureToken:true})}); const j=await r.json(); assert.equal(r.status,200,JSON.stringify(j));return j; }
async function call(data, jwt) { const r=await fetch(base,{method:'POST',headers:{'Content-Type':'application/json',...(jwt?{Authorization:`Bearer ${jwt}`}:{})},body:JSON.stringify({data})});return {status:r.status,body:await r.json()}; }
async function main(){
 const suffix=Date.now(); const h=await signup(`host-${suffix}@example.test`), m=await signup(`guest-${suffix}@example.test`);
 const group=db.collection('groups').doc(); await group.set({status:'open',hostUid:h.localId,version:1,memberCount:2,membershipRevision:1});
 for(const uid of [h.localId,m.localId]) await group.collection('members').doc(uid).set({ready:false});
 await group.collection('privatePreferences').doc(h.localId).set({halalRequired:false});
 await db.collection('users').doc(h.localId).collection('assistantSessions').doc('session-http').set({revision:1,lastRecommendation:{kind:'recommendation_reference',version:1,generationId:'generation-http',messageId:'message-http',mainPlaceIds:['place-alpha'],alternativePlaceIds:[]},expiresAt:Timestamp.fromMillis(Date.now()+60000)});
 const data={action:'selectAssistant',groupId:group.id,sessionId:'session-http',generationId:'generation-http',messageId:'message-http',placeId:'place-alpha',groupVersion:1,expectedSelectionId:null,requestId:'http-request-00000001'};
 let r=await call(data);assert.equal(r.status,401,JSON.stringify(r));
 r=await call({...data,groupId:'bad'},h.idToken);assert.equal(r.status,400,JSON.stringify(r));
 const cfg=db.collection('systemConfig').doc('groupAssistantSelection');
 r=await call(data,h.idToken);assert.equal(r.status,503,JSON.stringify(r));
 await cfg.set({schemaVersion:1,enabled:false,activationId:'http-activation-000001'});r=await call(data,h.idToken);assert.equal(r.status,503,JSON.stringify(r));
 await cfg.set({schemaVersion:1,enabled:true,activationId:'bad'});r=await call(data,h.idToken);assert.equal(r.status,503,JSON.stringify(r));
 await cfg.set({schemaVersion:1,enabled:true,activationId:'http-activation-000001'});
 const context={action:'assistantContext',groupId:group.id,sessionId:'session-http',sessionRevision:1,placeId:'place-alpha'};
 r=await call(context,h.idToken);assert.equal(r.status,200,JSON.stringify(r));assert.equal(r.body.result.generationId,'generation-http');assert.equal(r.body.result.hasUnknownDietaryRequirements,true);
 r=await call({...context,sessionRevision:2},h.idToken);assert.equal(r.status,400,JSON.stringify(r));
 r=await call(data,m.idToken);assert.equal(r.status,403,JSON.stringify(r));
 r=await call({...data,placeId:'place-other'},h.idToken);assert.equal(r.status,400,JSON.stringify(r));
 r=await call(data,h.idToken);assert.equal(r.status,200,JSON.stringify(r));const id=r.body.result.selectionId;assert.ok(id);
 r=await call({action:'vote',groupId:group.id,selectionId:id,vote:'yes',expectedVoteRevision:0,requestId:'http-vote-request00001'},m.idToken);assert.equal(r.status,200,JSON.stringify(r));
 r=await call({action:'confirm',groupId:group.id,selectionId:id},h.idToken);assert.equal(r.status,400,JSON.stringify(r));
 r=await call({action:'vote',groupId:group.id,selectionId:id,vote:'yes',expectedVoteRevision:0,requestId:'http-host-vote-000001'},h.idToken);assert.equal(r.status,200,JSON.stringify(r));
 r=await call({action:'confirm',groupId:group.id,selectionId:id},m.idToken);assert.equal(r.status,403,JSON.stringify(r));
 r=await call({action:'confirm',groupId:group.id,selectionId:id},h.idToken);assert.equal(r.status,200,JSON.stringify(r));assert.equal(r.body.result.state,'confirmed');
 r=await call({action:'reopen',groupId:group.id,selectionId:id,expectedVotingRound:0,requestId:'http-reopen-request001'},h.idToken);assert.equal(r.status,200,JSON.stringify(r));assert.equal(r.body.result.votingRound,1);
 r=await call({action:'vote',groupId:group.id,selectionId:id,vote:'no',expectedVoteRevision:1,expectedVotingRound:0,requestId:'http-stale-vote-00001'},m.idToken);assert.equal(r.status,409,JSON.stringify(r));
 await cfg.update({enabled:false});r=await call({action:'status',groupId:group.id},m.idToken);assert.equal(r.status,503,JSON.stringify(r));
 await cfg.set({schemaVersion:1,enabled:true,activationId:'http-activation-000002'});r=await call({action:'status',groupId:group.id},m.idToken);assert.equal(r.body.result.state,'stale',JSON.stringify(r));
 console.log('HTTP callable: authentication, validation, disabled/missing/malformed, host authorization, selection, member vote, disable and re-enable passed');
}
main().catch(e=>{console.error(e);process.exitCode=1});
