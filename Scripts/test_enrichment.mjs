import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";
import {PGlite} from "@electric-sql/pglite";
const c=vm.createContext({});
vm.runInContext(fs.readFileSync("docs/saved-content.js","utf8")+fs.readFileSync("docs/post-content.js","utf8")+fs.readFileSync("docs/enrichment.js","utf8")+";globalThis.rules=Enrichment;globalThis.Queue=EnrichmentQueue",c);
assert.equal(c.rules.due({image_url:"existing"}),true);
assert.equal(c.rules.due({enrichment_attempts:3}),false);
// The due rule (DESIGN.md section 7): X/Threads below version 3, or no words or no picture.
const xRow={platform:"x",url:"https://x.com/fx_a/status/2131293233345486865",title:"Sam Field on X",enrichment_version:2};
assert.equal(c.rules.due(xRow),true);
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post.",image_url:"https://pbs.twimg.com/profile_images/1/a.jpg"}),false);
assert.equal(c.rules.due({...xRow,enrichment_version:3,body_text:"Words of the post."}),true);       // still no picture
assert.equal(c.rules.due({...xRow,platform:"threads"}),true);
assert.equal(c.rules.due({...xRow,enrichment_attempts:3}),false);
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
const preview=c.rules.preview(row,{title:"Automatic title",description:"Captured text"},"a");
assert.equal(preview.title,"My title"); assert.equal(preview.body_text,"Captured text");
assert.ok(!Object.hasOwn(preview,"category_id")); assert.ok(!Object.hasOwn(preview,"note_text"));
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
