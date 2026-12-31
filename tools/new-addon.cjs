#!/usr/bin/env node
// Usage: node tools/new-addon.cjs my_hint PRIEST 35 "注意自保" 658
const {make}=require("../workshop/sdk.js");
const path=require("node:path"), fs=require("node:fs");
const [id,cls="ALL",hp="35",text="血量较低，注意自保",boss="0"]=process.argv.slice(2);
const p=make({id,cls,hp:Number(hp),text,encounter:Number(boss)});
const dir=path.resolve(process.cwd(),p.name);
fs.mkdirSync(dir);
fs.writeFileSync(path.join(dir,p.name+".toc"),p.toc,{flag:"wx"});
fs.writeFileSync(path.join(dir,"Hint.lua"),p.code,{flag:"wx"});
console.log(dir);
