const assert=require("node:assert/strict"), fs=require("node:fs");
const {make,connect}=require("../workshop/sdk.js");
const zip=require("../workshop/zip.js");
const input={id:"priest_guard",cls:"PRIEST",hp:35,text:"血量较低，注意自保",encounter:0};
for(const bad of [{hp:0},{hp:101},{encounter:-1},{id:"../x"},{text:"a\nb"},{text:"|H"},{cls:"__proto__"}])
  assert.throws(()=>make({...input,...bad}));
assert(make({...input,text:'a"b\\c'}).code.includes('a\\"b\\\\c'));
const p=make(input);
assert.equal(p.code,fs.readFileSync(__dirname+"/../examples/Chrono_priest_guard/Hint.lua","utf8"));
assert.equal(p.toc,fs.readFileSync(__dirname+"/../examples/Chrono_priest_guard/Chrono_priest_guard.toc","utf8"));
if(process.argv[2]) fs.writeFileSync(process.argv[2],zip(p));
let handler, request;
const origin="https://example.org";
const host={parent:{postMessage(msg,target) {assert.equal(target,origin);request=msg}},
  addEventListener(k,f){handler=f}, removeEventListener(k,f){assert.equal(f,handler);handler=null}};
const api=connect(host,origin);
(async()=>{
  const init={origin,source:host.parent,data:{type:"aze:init",payload:{permissions:{auth:true}}}};
  handler({...init,origin:"https://invalid.example"});
  handler({...init,source:{}});
  await assert.rejects(api.classes());
  handler(init);
  await assert.rejects(api.tree("PRIEST&user=1"));
  const response=api.tree("PRIEST");
  assert.equal(request.params.path,"/api/talents/tree?server=titan&cls=PRIEST");
  handler({...init,data:{type:"aze:response",id:request.id,result:42}});
  assert.equal(await response,42);
  const pending=api.classes();
  api.close();
  await assert.rejects(pending);
  assert.equal(handler,null);
  console.log("PASS SDK, scaffold and permissions");
})().catch(e=>{console.error(e);process.exitCode=1});
