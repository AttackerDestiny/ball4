import test from 'node:test';import assert from 'node:assert/strict';import {readFile}from'node:fs/promises';import{randomUUID}from'node:crypto';import{PGlite}from'@electric-sql/pglite';
async function fixture(){const db=new PGlite();await db.exec('create role anon;create role authenticated;');for(const name of ['202611270001_vichop.sql','202611270002_durable_outcome_receipts.sql','202611270003_auto_enrollment.sql','202611270004_rooms.sql','202611270005_room_settings_sync.sql','202611270006_room_pause_rpc.sql','202612050001_eligible_discovery.sql','202612060001_previous_destination.sql'])await db.exec(await readFile(new URL('../supabase/migrations/'+name,import.meta.url),'utf8'));const setup='setup-key-'.repeat(8);for(const role of ['searcher','killer'])await db.query("insert into vichop.installations(role,key_hash) values($1,encode(sha256(convert_to($2,'UTF8')),'hex'))",[role,setup+role]);const join=async(role,room,token=randomUUID()+randomUUID(),id=randomUUID())=>({token,result:(await db.query('select public.vichop_join_room($1,$2,$3,$4,$5,$6,$7) result',[setup+role,role,id,'123456',token,room,role])).rows[0].result,id});const rpc=async(token,op,args={})=>(await db.query('select public.vichop_rpc($1,$2,$3::jsonb) result',[token,op,JSON.stringify(args)])).rows[0].result;const room=async(token,args={})=>(await db.query('select public.vichop_room($1,$2::jsonb) result',[token,JSON.stringify(args)])).rows[0].result;return{db,join,rpc,room};}
test('room enrollment is normalized and identities cannot change rooms',async()=>{const f=await fixture();try{const a=await f.join('searcher','  My Room  '),b=await f.join('killer','my room');assert(a.result.ok);assert.equal(a.result.roomId,b.result.roomId);assert.equal((await f.join('searcher','other',a.token,a.id)).result.error,'identity_belongs_to_other_room');assert.equal((await f.join('searcher','!')).result.error,'invalid_room_key');}finally{await f.db.close()}});
test('finds and online peers are isolated between rooms',async()=>{const f=await fixture();try{const s=await f.join('searcher','room a'),a=await f.join('killer','room a'),b=await f.join('killer','room b');const job=randomUUID();const allocation=await f.rpc(s.token,'allocate',{jobId:job,requestId:randomUUID()});const pub=await f.rpc(s.token,'publish',{jobId:job,reservationToken:allocation.reservationToken,level:12,hold:true,requestId:randomUUID()});assert(pub.ok);assert.equal((await f.rpc(b.token,'claim',{requestId:randomUUID()})).jobId,null);const claim=await f.rpc(a.token,'claim',{requestId:randomUUID()});assert.equal(claim.eventId,pub.eventId);assert((await f.room(s.token)).peers.every(p=>p.name!=='other'));assert.equal((await f.room(b.token)).peers.length,1);await f.room(a.token,{jobId:job,state:'FIGHTING'});assert((await f.room(s.token,{eventId:pub.eventId})).arrived);}finally{await f.db.close()}});
test('only Main can share search settings and malformed settings are refused',async()=>{const f=await fixture();try{const a=await f.join('killer','shared room'),s=await f.join('searcher','shared room');const settings={minLevel:3,maxLevel:15,onlyGifted:true,maxInServer:4,hopDelay:5,paused:true,windy:{},sprout:{},mondo:{}};assert((await f.room(a.token,{settings})).ok);assert.deepEqual((await f.room(s.token)).settings,settings);assert.equal((await f.room(s.token,{settings})).error,'forbidden');assert((await f.room(a.token,{settings:{...settings,minLevel:20,maxLevel:1}})).ok===false);await f.db.exec('set role anon');await assert.rejects(f.db.query('select * from vichop.rooms'),/permission denied/);}finally{await f.db.close()}});
test('room pause is writable by either role and visible to both heartbeats',async()=>{const f=await fixture();try{const a=await f.join('killer','sync room'),b=await f.join('searcher','sync room');assert((await f.room(a.token,{paused:true})).settings.paused);assert.equal((await f.room(b.token)).settings.paused,true);assert.equal((await f.room(b.token,{paused:false})).settings.paused,false);assert.equal((await f.room(a.token)).settings.paused,false);}finally{await f.db.close()}});

test('Main can allocate a destination for optional solo search without crossing claim roles',async()=>{const f=await fixture();try{const main=await f.join('killer','solo room');const candidate=randomUUID();await f.db.query('insert into vichop.candidates values($1,5,6,clock_timestamp())',[candidate]);assert.equal((await f.rpc(main.token,'allocate',{jobId:randomUUID(),maxInServer:4,requestId:randomUUID()})).jobId,null);await f.db.query('update vichop.candidates set playing=2');assert.equal((await f.rpc(main.token,'allocate',{jobId:randomUUID(),maxInServer:4,requestId:randomUUID()})).jobId,candidate);}finally{await f.db.close()}});

test('busy shared pool refills from low-population pages and makes space at capacity', async () => {
  const f = await fixture();
  try {
    const s = await f.join('searcher', 'refill room');
    await f.db.exec("insert into vichop.candidates select gen_random_uuid(),5,6,clock_timestamp() from generate_series(1,500); update vichop.control set cursor='busy-page'");
    const current = randomUUID();
    const allocation = await f.rpc(s.token, 'allocate', {jobId: current, maxInServer: 5, requestId: randomUUID()});
    assert.equal(allocation.jobId, null);
    assert.equal(allocation.refill.cursor, '');
    const candidate = randomUUID();
    const discovery = await f.rpc(s.token, 'discovery', {
      token: allocation.refill.token, candidates: [{jobId: candidate, playing: 1, maxPlayers: 6}], cursor: 'low-page',
    });
    assert.equal(discovery.accepted, 1);
    assert.equal((await f.db.query('select count(*)::integer n from vichop.candidates')).rows[0].n, 500);
    const next = await f.rpc(s.token, 'allocate', {jobId: current, maxInServer: 5, reservationToken: allocation.reservationToken, requestId: randomUUID()});
    assert.equal(next.jobId, candidate);
    // The patch is safe to apply again to an already updated gateway.
    await f.db.exec(await readFile(new URL('../supabase/migrations/202612050001_eligible_discovery.sql', import.meta.url), 'utf8'));
    assert((await f.rpc(s.token, 'hello')).ok);
  } finally { await f.db.close(); }
});

for (const blockedBy of ['visits', 'reservations', 'expired']) {
  test(`${blockedBy} do not suppress discovery and visit exhaustion preserves pagination`, async () => {
    const f = await fixture();
    try {
      const s = await f.join('searcher', 'eligible room');
      await f.db.exec("insert into vichop.candidates select gen_random_uuid(),1,6,clock_timestamp() from generate_series(1,40); update vichop.control set cursor='next-page',cleanup_at=clock_timestamp()");
      if (blockedBy === 'visits') {
        await f.db.query('insert into vichop.visits select $1,job_id,clock_timestamp() from vichop.candidates', [s.result.deviceId]);
      } else if (blockedBy === 'reservations') {
        const other = await f.join('searcher', 'other room');
        await f.db.query("insert into vichop.reservations(job_id,device_id,expires_at) select job_id,$1,clock_timestamp()+interval '120 seconds' from vichop.candidates", [other.result.deviceId]);
      } else {
        await f.db.exec("update vichop.candidates set discovered_at=clock_timestamp()-interval '181 seconds'");
      }
      const allocation = await f.rpc(s.token, 'allocate', {jobId: randomUUID(), maxInServer: 5, requestId: randomUUID()});
      assert.equal(allocation.jobId, null);
      assert.equal(allocation.refill.cursor, 'next-page');
      // A second phone cannot bypass the existing discovery lease or cooldown.
      const second = await f.join('searcher', 'eligible room');
      assert.equal((await f.rpc(second.token, 'allocate', {jobId: randomUUID(), maxInServer: 5, requestId: randomUUID()})).refill, null);
      await f.db.exec("update vichop.control set discovery_expires_at=null,cooldown_until=clock_timestamp()+interval '30 seconds'");
      assert.equal((await f.rpc(second.token, 'allocate', {jobId: randomUUID(), maxInServer: 5, requestId: randomUUID()})).refill, null);
    } finally { await f.db.close(); }
  });
}

for (const skipCurrent of [false, true]) {
  test(`previous prepared server is released and replaced (skipCurrent=${skipCurrent})`, async () => {
    const f = await fixture();
    try {
      const s = await f.join('searcher', 'previous room');
      const previous = randomUUID(), current = randomUUID(), destination = randomUUID();
      await f.db.query("insert into vichop.reservations(job_id,device_id,expires_at) values($1,$2,clock_timestamp()+interval '120 seconds')", [previous, s.result.deviceId]);
      await f.db.query('insert into vichop.candidates values($1,2,6,clock_timestamp())', [destination]);
      const args = {jobId: current, previousJobId: previous, skipCurrent, requestId: randomUUID()};
      const allocation = await f.rpc(s.token, 'allocate', args);
      assert(allocation.ok);
      assert.equal(allocation.jobId, destination);
      assert.equal(allocation.currentAccepted, !skipCurrent);
      assert.equal((await f.db.query('select count(*)::integer n from vichop.reservations where job_id=$1', [previous])).rows[0].n, 0);
      assert.equal((await f.rpc(s.token, 'allocate', args)).token, allocation.token);
      assert.equal((await f.rpc(s.token, 'allocate', {...args, requestId: randomUUID(), reservationToken: allocation.reservationToken})).jobId, destination);
    } finally { await f.db.close(); }
  });
}

test('previous destination cleanup preserves other devices and departure handoffs', async () => {
  const f = await fixture();
  try {
    const s = await f.join('searcher', 'previous room'), other = await f.join('searcher', 'other room');
    const previous = randomUUID(), current = randomUUID();
    await f.db.query("insert into vichop.reservations(job_id,device_id,expires_at) values($1,$2,clock_timestamp()+interval '120 seconds')", [previous, other.result.deviceId]);
    await f.rpc(s.token, 'allocate', {jobId: current, previousJobId: previous, requestId: randomUUID()});
    assert.equal((await f.db.query('select device_id from vichop.reservations where job_id=$1', [previous])).rows[0].device_id, other.result.deviceId);
    await f.db.query('update vichop.reservations set device_id=$2,departing=true where job_id=$1', [previous, s.result.deviceId]);
    const result = await f.rpc(s.token, 'allocate', {jobId: current, previousJobId: previous, skipCurrent: true, requestId: randomUUID()});
    assert.equal(result.jobId, null);
    assert.equal((await f.db.query('select departing from vichop.reservations where job_id=$1', [previous])).rows[0].departing, true);
    await f.db.exec(await readFile(new URL('../supabase/migrations/202612060001_previous_destination.sql', import.meta.url), 'utf8'));
    assert((await f.rpc(s.token, 'hello')).ok);
  } finally { await f.db.close(); }
});
