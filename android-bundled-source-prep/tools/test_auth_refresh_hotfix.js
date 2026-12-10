const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const root=path.join(__dirname,'../build/android/app/src/main/assets');
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
const dash=read('big-brother-dashboard/mobile.js'),inv=read('big-brother-invoice-generator/supabase-adapter.js'),overview=read('big-brother-dashboard/mobile-user-overview.js');
for(const s of [dash,inv,overview])new Function(s);
const cut=(s,a,b)=>{const i=s.indexOf(a),j=s.indexOf(b,i+1);assert(i>=0&&j>i);return s.slice(i,j)};
const dFactory=new Function('localStorage','navigator','fetch','window',"let session=null;const SUPABASE_URL='https://example.invalid',SUPABASE_KEY='test',SESSION_KEY='session';"+cut(dash,'function readSession()','function isSessionAuthError(')+cut(dash,'// Share one refresh','async function signIn(')+'return refreshSession;');
const iFactory=new Function('localStorage','navigator','fetch',"let bbSession=null;const BB_SUPABASE_URL='https://example.invalid',BB_SUPABASE_KEY='test',BB_SESSION_KEY='session';"+cut(inv,'  function bbReadSession()','  // Coalesce refreshes')+cut(inv,'  // Coalesce refreshes','  async function bbEnsureSession()')+'return bbRefreshSession;');
async function run(){
 const store=new Map(),fresh={user:{id:'u'},access_token:'new',refresh_token:'r2',expires_at:Math.floor(Date.now()/1000)+3600};
 const expired={user:{id:'u'},access_token:'old',refresh_token:'r',expires_at:1};
 const ls={getItem:k=>store.get(k)||null,setItem:(k,v)=>store.set(k,v),removeItem:k=>store.delete(k)};
 const seed=()=>store.set('session',JSON.stringify(expired));
 let queue=Promise.resolve(),count=0,mode=429;
 const navigator={locks:{request:(name,fn)=>{assert.equal(name,'BB_SUPABASE_DEV_SESSION_REFRESH_V1');const job=queue.then(fn);queue=job.catch(()=>{});return job}}};
 const fetch=async()=>{count++;return mode===429?{status:429,headers:{get:()=>null}}:{status:200,ok:true,headers:{get:()=>null},text:async()=>JSON.stringify(fresh)}};
 const w={};seed();const d=dFactory(ls,navigator,fetch,w),i=iFactory(ls,navigator,fetch);
 const o=new Function('window',cut(overview,'async function refreshSession(rejectedToken)','async function rpc(')+'return refreshSession;')(w);
 const all=()=>Array.from({length:30},(_,j)=>[d,i,o][j%3]());
 const failure=await Promise.allSettled(all());assert(failure.every(x=>x.status==='rejected'));assert.equal(count,1);
 await Promise.allSettled(all());assert.equal(count,1);
 // New views, after cooldown: share a single successful refresh.
 store.delete('BB_SUPABASE_DEV_SESSION_REFRESH_COOLDOWN_V1');mode=200;
 const d2=dFactory(ls,navigator,fetch,{}),i2=iFactory(ls,navigator,fetch);
 const success=await Promise.all(Array.from({length:30},(_,j)=>(j%2?d2:i2)()));
 assert(success.every(x=>x.access_token==='new'));assert.equal(count,2);
 assert.equal((await d2('old')).access_token,'new');assert.equal(count,2);
 console.log('PASS native dashboard, overview and invoice shared refresh, rate limit cooldown and fresh token reuse');
}
run().catch(e=>{console.error(e);process.exitCode=1});
