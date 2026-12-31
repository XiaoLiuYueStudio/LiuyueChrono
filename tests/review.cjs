const fs=require('node:fs'), path=require('node:path'), vm=require('node:vm')
const assert = require("node:assert/strict")
const addon=path.resolve(__dirname,'../LiuyueChrono_Review')
const C = vm.runInThisContext(fs.readFileSync(path.join(addon,"ReviewCore.js"), "utf8") + "\n;typeof LiuyueReview === 'undefined' ? module.exports : LiuyueReview");
const actor = "Player-1-00000001";
const enemy = "Creature-0-0-0-0-16524-0000000001";
const base = [actor, "测试角色", "0x511", "0x0", enemy, "埃兰之影", "0xa48", "0x0"];
const self = [...base.slice(0,4),actor,"测试角色","0x511","0x0"];
const hostile = [...base.slice(4), ...base.slice(0,4)];
const line = (t, values) => `12/15/2026 20:00:${String(t).padStart(2,"0")}.0000  ${values.join(",")}`;
const details = [actor,"0000000000000000", ...Array(16).fill(0)];
const hit = (event,t,crit, extra=[]) => line(t,[event,...base,...extra,...details,120,130,5,1,0,0,10,crit ? 1 : "nil","nil","nil",...(extra.length?["ST"]:[])]);
const fixture = [
 line(0,["COMBAT_LOG_VERSION",9,"ADVANCED_LOG_ENABLED",1,"BUILD_VERSION","3.80.2","PROJECT_ID",11]),
 line(1,["ENCOUNTER_START",658,"埃兰之影",3,10,532]),
 hit("SWING_DAMAGE",2,false), hit("SWING_DAMAGE_LANDED",2,false),
 line(3,["SPELL_AURA_APPLIED",...self,6774,"切割",1,"BUFF"]),
 hit("SWING_DAMAGE",4,true),
 line(5,["SPELL_CAST_SUCCESS",...self,51713,"暗影之舞",1]),
 line(5,["SPELL_AURA_APPLIED",...self,51713,"暗影之舞",1,"BUFF"]),
 line(6,["SPELL_AURA_APPLIED",...self,31665,"敏锐大师",1,"BUFF"]),
 line(7,["SPELL_CAST_SUCCESS",...base,48691,"伏击",1]),
 hit("SPELL_DAMAGE",7,true,[48691,"伏击",1]),
 line(8,["SPELL_AURA_APPLIED",...hostile,29946,"烈焰花环",4,"DEBUFF"]),
 line(9,["SPELL_CAST_SUCCESS",...base,36554,"暗影步",1]),
 line(10,["SPELL_AURA_REMOVED",...self,31665,"敏锐大师",1,"BUFF"]),
 line(12,["SPELL_AURA_REMOVED",...self,51713,"暗影之舞",1,"BUFF"]),
 line(13,["SPELL_CAST_SUCCESS",...base,51690,"杀戮盛筵",1]),
 line(14,["SPELL_CAST_SUCCESS",...self,13877,"剑刃乱舞",1]),
 line(14,["SPELL_AURA_APPLIED",...self,13877,"剑刃乱舞",1,"BUFF"]),
 hit("SPELL_DAMAGE",15,false,[22482,"剑刃乱舞",1]),
 line(16,["SPELL_AURA_REMOVED",...self,13877,"剑刃乱舞",1,"BUFF"]),
 line(17,["SPELL_CAST_SUCCESS",...base,57993,"毒伤",1]),
 line(17,["SPELL_AURA_APPLIED",...self,57993,"毒伤",1,"BUFF"]),
 line(19,["SPELL_AURA_REFRESH",...self,57993,"毒伤",1,"BUFF"]),
 line(21,["SPELL_AURA_REMOVED",...self,57993,"毒伤",1,"BUFF"]),
 line(22,["SPELL_AURA_APPLIED",...base,48160,"吸血鬼之触",1,"DEBUFF"]),
 hit("SPELL_PERIODIC_DAMAGE",25,true,[48160,"吸血鬼之触",1]),
 line(29,["SPELL_AURA_REMOVED",...base,48160,"吸血鬼之触",1,"DEBUFF"]),
 line(30,["ENCOUNTER_END",658,"埃兰之影",3,10,1]),
].join("\n");
(async()=>{
 const fake=new Blob([fixture]), fights=await C.indexLog(fake);
 assert.equal(fights.length,1);
 const r=await C.analyze(fake,fights[0],actor);
 assert.equal(r.damage,625);
 assert.equal(r.combat[0].windows[0].copies,1);
 assert.deepEqual(r.assassination.refreshes,[18]);
 assert.equal(r.shadow[0].confirmedSeconds,7);
 assert.equal(r.shadow[0].hits,1);
 assert.equal(r.skills.find(x=>x.name==="近战普攻").crits,1);
 assert.equal(r.skills.find(x=>x.name==="近战普攻").hits,2);
 assert.equal(r.rogue.eligible,2);
 assert.deepEqual(r.rogue.uncovered,[1]);
 assert.equal(r.rogue.dance[0].ambushes,1);
 assert.equal(r.rogue.dance[0].masterSeconds,4);
 assert.equal(r.wreathSteps.length,1);
 assert.match(C.compareCrit({hits:100,crits:90},{hits:100,crits:25}),/偏脸好/);
 assert.match(C.compareCrit({hits:100,crits:20},{hits:100,crits:70}),/偏脸差/);
 assert.match(C.compareCrit({hits:4,crits:4},{hits:100,crits:22}),/样本不足/);

 console.log('PASS offline review')
})().catch(err=>{console.error(err);process.exitCode=1})
