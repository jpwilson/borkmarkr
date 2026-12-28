import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";
import {PGlite} from "@electric-sql/pglite";
const c=vm.createContext({});
vm.runInContext(fs.readFileSync("docs/saved-content.js","utf8")+fs.readFileSync("docs/post-content.js","utf8")+fs.readFileSync("docs/enrichment.js","utf8")+";globalThis.rules=Enrichment;globalThis.Queue=EnrichmentQueue;globalThis.Budget=EnrichmentBudget",c);
assert.equal(c.rules.due({image_url:"existing"}),true);
assert.equal(c.rules.due({enrichment_attempts:3}),false);
// The due rule (DESIGN.md section 7): X/Threads below version 3, or no words or no picture.
const xRow={platform:"x",url:"https://x.com/fx_a/status/2131293233345486865",title:"Sam Field on X",enrichment_version:2};
assert.equal(c.rules.due(xRow),true);
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post.",image_url:"https://pbs.twimg.com/profile_images/1/a.jpg"}),false);
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post."}),true);       // still no picture
assert.equal(c.rules.due({...xRow,platform:"threads"}),true);
assert.equal(c.rules.due({...xRow,enrichment_attempts:3}),true);   // the X re-read allows 6
assert.equal(c.rules.due({...xRow,enrichment_attempted_at:new Date(1000).toISOString()},1000+60000),false); // cool-down
assert.equal(c.rules.due({...xRow,enrichment_attempted_at:new Date(1000).toISOString()},1000+3600000),true);
assert.equal(c.rules.due({...xRow,deleted_at:"2026-12-01"}),false);
const webRow={platform:"web",url:"https://notes.example/a",title:"A guide",enrichment_version:2,image_url:"https://notes.example/a.jpg"};
assert.equal(c.rules.due(webRow),true);                                   // lacks words
assert.equal(c.rules.due({...webRow,enrichment_attempts:3}),false);
assert.equal(c.rules.due({...webRow,body_text:"What the page says about itself."}),false);
assert.equal(c.rules.due({...webRow,body_text:"What the page says.",image_url:null,enrichment_version:0}),true); // lacks a picture
// Order: X first, then newest saved first.
assert.deepEqual(c.rules.order([{id:"w-new",platform:"web",saved_at:"2026-12-10"},{id:"x-old",platform:"x",saved_at:"2026-01-01"},{id:"x-new",platform:"x",saved_at:"2026-12-01"},{id:"w-old",platform:"web",saved_at:"2025-01-01"}]).map(r=>r.id).join(),"x-new,x-old,w-new,w-old");
// The RPC payload: only keys apply_bookmark_preview reads, only with values; X and Threads stamped 3 once they have words.
assert.deepEqual(JSON.parse(JSON.stringify(c.rules.payload(xRow,{body_text:"Words.",image_url:"https://pbs.twimg.com/media/a.jpg",truncated:true,quoted:{title:"q"},duration_seconds:9,author_handle:"fx_a"}))),{body_text:"Words.",image_url:"https://pbs.twimg.com/media/a.jpg",enrichment_version:3});
assert.deepEqual(JSON.parse(JSON.stringify(c.rules.payload(xRow,null))),{enrichment_version:2});
assert.deepEqual(JSON.parse(JSON.stringify(c.rules.payload({...xRow,title:'Sam on X: "Words in the title."'},null))),{enrichment_version:3});
assert.deepEqual(JSON.parse(JSON.stringify(c.rules.payload({platform:"web"},{title:"A guide",posted_at:"2026-12-01T00:00:00Z",avatar_url:""}))),{title:"A guide",posted_at:"2026-12-01T00:00:00Z",enrichment_version:2});
assert.deepEqual(JSON.parse(JSON.stringify(c.rules.payload({platform:"web",enrichment_version:1},{image_url:"https://notes.example/a.jpg"}))),{image_url:"https://notes.example/a.jpg",enrichment_version:1});
// Attempts: the X/Threads re-read allows 6; lacking words or a picture allows 3.
assert.equal(c.rules.due({...xRow,enrichment_attempts:4}),true);
assert.equal(c.rules.due({...xRow,enrichment_attempts:5,platform:"threads"}),true);
assert.equal(c.rules.due({...xRow,enrichment_attempts:6}),false);
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post.",enrichment_attempts:2}),true);  // no picture
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post.",enrichment_attempts:3}),false);
// Order: X lacking a picture, then other X, then the rest; newest first in each.
assert.equal(c.rules.order([{id:"x-pic-new",platform:"x",image_url:"a",saved_at:"2026-12-12"},{id:"w",platform:"web",saved_at:"2026-12-13"},{id:"x-bare-old",platform:"x",saved_at:"2026-01-01"},{id:"x-bare-new",platform:"x",saved_at:"2026-12-01"}]).map(r=>r.id).join(),"x-bare-new,x-bare-old,x-pic-new,w");
// gainedWords: once, when a background read brings the first words; not on a forced read, or with no new words.
{
  const heard=[], row={id:"t",platform:"tiktok",url:"https://vt.tiktok.com/ZS1/",title:"@ZS1 on TikTok",updated_at:"s"};
  const run=async(r,save,opts)=>{const q=new c.Queue({session:()=>({user_id:"o"}),rows:()=>[r],budget:{take:()=>true},preview:async()=>({}),save,changed:()=>{},gainedWords:x=>heard.push(x.id)});await q.run(opts);};
  const worded=async r=>[{...r,body_text:"Five tools for makers"}];
  await run({...row},worded); assert.equal(heard.length,1);
  await run({...row},worded,{id:"t",force:true}); await run({...row},async r=>[{...r}]); await run({...row,body_text:"Had words"},worded);
  assert.equal(heard.length,1);
}
// The daily budget: 150 background preview calls per account per local day.
{
  const DAY=Date.UTC(2026,11,16,12); let clock=DAY;
  const store=new Map(), storage={getItem:k=>store.get(k)??null,setItem:(k,v)=>store.set(k,String(v))};
  const budget=new c.Budget({clock:()=>clock,storage});
  const rows=[...Array.from({length:152},(_,i)=>({id:"x"+i,platform:"x",url:`https://x.com/fx/status/${2126693642138554385n+BigInt(i)}`,saved_at:new Date(DAY-i*60000).toISOString(),updated_at:"s"})),
    {id:"web",platform:"web",url:"https://notes.example/a",saved_at:"2020-01-01",updated_at:"s",image_url:"https://notes.example/a.jpg"}];
  const calls={full:[],free:[]}; let saves=0;
  const q=new c.Queue({session:()=>({user_id:"owner"}),rows:()=>rows,clock:()=>clock,budget,
    preview:async(r,{usePreview}={})=>{(usePreview?calls.full:calls.free).push(r.id);return usePreview?{image_url:"p"}:(r.id==="x151"?null:{body_text:"Words from oEmbed."});},
    save:async r=>{saves++;Object.assign(r,{enrichment_version:3,body_text:"Words.",image_url:r.id==="x150"?null:"p"});return [r];},changed:()=>{}});
  for (let pass=0;pass<45;pass++) await q.run();
  assert.equal(calls.full.length,150);                                  // the 150 newest X posts
  assert.equal(calls.full[0],"x0"); assert.equal(calls.full[149],"x149");
  assert.deepEqual(calls.free.join(),"x150,x151");                       // the 151st onward: oEmbed only
  assert.equal(saves,151);                                              // x151's oEmbed gave nothing: no write
  assert.ok(!calls.full.includes("web") && !calls.free.includes("web")); // needs preview: left alone today
  assert.equal(budget.used("owner"),150); assert.equal(budget.left("owner"),0);
  assert.deepEqual(JSON.parse(store.get("bm.enrich-budget")),{day:"2026-12-16",n:{owner:150}});
  // A forced "Read the post again" is never blocked and never counted.
  await q.run({id:"x3",force:true}); assert.equal(calls.full.at(-1),"x3"); assert.equal(budget.used("owner"),150);
  // Another account has its own allowance.
  assert.equal(budget.left("other"),150);
  // A new local day resets it, and the row left alone is read.
  clock=DAY+86400000; assert.equal(budget.left("owner"),150);
  await q.run(); assert.deepEqual(calls.full.slice(-3).join(),"x150,x151,web"); assert.equal(budget.used("owner"),3); // x150 still lacks its picture, x151 its words
  // Storage that throws: counted in memory instead.
  const broken={getItem:()=>{throw new Error("denied");},setItem:()=>{throw new Error("denied");}};
  const mem=new c.Budget({clock:()=>DAY,storage:broken,limit:2});
  assert.equal(mem.take("o"),true); assert.equal(mem.take("o"),true); assert.equal(mem.take("o"),false); assert.equal(mem.used("o"),2);
  const none=new c.Budget({clock:()=>DAY,storage:null,limit:1});
  assert.equal(none.take("o"),true); assert.equal(none.take("o"),false);
}
// The queue picks X first and stops for the session on 401 or 429.
{
  for (const status of [401,429]) {
    let reads=0; const seen=[];
    const rows=[{id:"w",platform:"web",saved_at:"2026-12-10",updated_at:"s"},...Array.from({length:5},(_,i)=>({id:"x"+i,platform:"x",saved_at:`2026-12-0${i+1}`,updated_at:"s"}))];
    const q=new c.Queue({session:()=>({user_id:"owner"}),rows:()=>rows,preview:async r=>{reads++;seen.push(r.id);const e=new Error("stop");e.status=status;throw e;},save:async()=>[],changed:()=>{},clock:()=>9000000});
    const s1=await q.run(); assert.equal(s1.stopped,true); assert.deepEqual(seen,["x4","x3","x2","x1"]);
    const s2=await q.run({id:"w",force:true}); assert.equal(s2.stopped,true); assert.equal(s2.failed,1); assert.equal(reads,4);
  }
}
const row={id:"one",title:"My title",title_edited:true,category_id:"health",tags:["mine"],updated_at:"one",note_text:"private"};
let saves=0, changed=0, rows=[row], release;
const queue=new c.Queue({session:()=>({user_id:"owner"}),rows:()=>rows,preview:()=>new Promise(r=>release=r),save:async()=>{saves++;return [row]},changed:()=>changed++,clock:()=>9000000});
const pending=queue.run(); row.updated_at="edited"; release({}); await pending; assert.equal(saves,0);
const queue2=new c.Queue({session:()=>({user_id:"owner"}),rows:()=>Array.from({length:30},(_,i)=>({id:String(i),updated_at:"one"})),preview:async()=>({}),save:async r=>{saves++;return [r]},changed:()=>changed++,clock:()=>9000000});
await queue2.run(); assert.equal(saves,4); await queue2.run(); assert.equal(saves,8);
const db=new PGlite();
await db.exec(`create role authenticated; create schema auth; create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create table bookmarks(id text,owner_id uuid,title text,body_text text,image_url text,author text,updated_at timestamptz,deleted_at timestamptz,category_id text,tags text[],note_text text);
alter table bookmarks enable row level security; create policy own on bookmarks for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
grant usage on schema public,auth to authenticated; grant select,update on bookmarks to authenticated;`);
await db.exec(fs.readFileSync("supabase/migrations/0016_enrichment_provenance.sql","utf8"));
await db.exec(`insert into bookmarks(id,owner_id,title,updated_at,title_edited,category_id,tags,note_text) values('one','11111111-1111-4111-8111-111111111111','Mine','2026-09-12',true,'health',array['mine'],'private');set role authenticated;select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);`);
const payload=JSON.stringify({title:"Automatic",body_text:"Captured text",enrichment_version:2});
assert.equal((await db.query("select * from apply_bookmark_preview('one','2026-09-11',$1)",[payload])).rows.length,0);
const saved=(await db.query("select * from apply_bookmark_preview('one','2026-09-12',$1)",[payload])).rows[0];
assert.equal(saved.title,"Mine"); assert.equal(saved.body_text,"Captured text"); assert.equal(saved.category_id,"health"); assert.equal(saved.note_text,"private"); assert.deepEqual(saved.tags,["mine"]);
await db.exec("select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false)");
assert.equal((await db.query("select * from apply_bookmark_preview('one',$1,$2)",[saved.updated_at,payload])).rows.length,0);
await db.close();
console.log("Enrichment bounds/resume, in-flight edit race, PostgreSQL CAS and owner isolation passed.");
