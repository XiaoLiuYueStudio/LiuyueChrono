/* SPDX-License-Identifier: GPL-3.0-only */
(function(root) {
  "use strict";
  const classes={ALL:"全职业",DEATHKNIGHT:"死亡骑士",DRUID:"德鲁伊",HUNTER:"猎人",MAGE:"法师",
    PALADIN:"圣骑士",PRIEST:"牧师",ROGUE:"潜行者",SHAMAN:"萨满",WARLOCK:"术士",WARRIOR:"战士"};
  function lua(s) { return '"'+s.replace(/\\/g,"\\\\").replace(/"/g,'\\"')+'"'; }
  function make(o) {
    if(!/^[a-z][a-z0-9_]{2,31}$/.test(o.id) || typeof o.id!=="string")
      throw Error("标识须以小写字母开头，限 3 到 32 位小写字母、数字和下划线");
    if(!Object.hasOwn(classes,o.cls)) throw Error("请选择职业");
    if(typeof o.text!=="string" || !o.text.trim() || /[\x00-\x1f\x7f|]/.test(o.text) ||
      new TextEncoder().encode(o.text).length>60) throw Error("提醒限 60 字节，不能包含控制符或竖线");
    if(!Number.isInteger(o.hp)||o.hp<1||o.hp>100) throw Error("生命值必须在 1 到 100 之间");
    if(!Number.isInteger(o.encounter)||o.encounter<0||o.encounter>99999) throw Error("请填写有效的首领编号，0 表示不限");
    const conditions=["s.enabled","s.combat"];
    if(o.cls!=="ALL") conditions.push("s.class == "+lua(o.cls));
    if(o.encounter) conditions.push("s.encounter == "+o.encounter);
    conditions.push("s.health <= "+o.hp);
    const name="Chrono_"+o.id;
    const toc=["## Interface: 38002","## Title: "+name,"## Version: 1.0.0",
      "## Dependencies: LiuyueChrono","Hint.lua",""].join("\n");
    const code=["-- SPDX-License-Identifier: GPL-3.0-only","local api = LiuyueChronoAPI",
      "if not api or api.version ~= 1 then return end",
      'api.RegisterHint("'+o.id+'", function(s)',
      "    if "+conditions.join(" and ")+" then",
      "        return "+lua(o.text.trim()),"    end","end)",""].join("\n");
    return {name,toc,code};
  }

  // Each application opts into a specific trusted host. The editor uses no auth.
  function connect(host, origin, onReady) {
    if(!host || !host.parent || host.parent===host || new URL(origin).origin!==origin ||
       !(origin.startsWith("https://") || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)))
      throw Error("invalid host");
    let seq=0, authorized=false, closed=false;
    const pending=new Map();
    function finish(id,result,error){
      const p=pending.get(id);
      if(!p) return;
      clearTimeout(p.timer);
      pending.delete(id);
      if(error) p.reject(Error(String(error))); else p.resolve(result);
    }
    function receive(ev) {
      if(ev.source!==host.parent || ev.origin!==origin || closed) return;
      const d=ev.data||{};
      if(d.type==="aze:init") {
        authorized=d.payload?.permissions?.auth===true;
        if(onReady) onReady({platformVersion:d.payload?.platformVersion,authorized});
      } else if(d.type==="aze:response") finish(d.id,d.result,d.error);
    }
    host.addEventListener("message", receive);
    function get(path) {
      if(!authorized || closed) return Promise.reject(Error("需要工坊授权"));
      const id=++seq;
      return new Promise((resolve,reject)=>{
        pending.set(id,{resolve,reject,timer:setTimeout(()=>finish(id,null,"工坊超时"),8000)});
        try { host.parent.postMessage({type:"aze:request",id,method:"api.get",params:{path}},origin); }
        catch(e){finish(id,null,e);}
      });
    }
    return {
      classes:()=>get("/api/talents/classes?server=titan"),
      tree(cls) {
        if(cls==="ALL" || !Object.hasOwn(classes,cls)) return Promise.reject(Error("职业无效"));
        return get("/api/talents/tree?server=titan&cls="+cls);
      },
      close() {
        closed=true;
        host.removeEventListener("message",receive);
        for(const id of pending.keys()) finish(id,null,"已断开");
      }
    };
  }
  const sdk=Object.freeze({version:1,classes:Object.freeze(classes),make,connect});
  if(typeof module!=="undefined" && module.exports) module.exports=sdk;
  else root.ChronoSDK=sdk;
})(globalThis);
