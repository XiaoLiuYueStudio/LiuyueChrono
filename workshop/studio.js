const $=id=>document.getElementById(id);
let project, tab="code";
for(const [key,title] of Object.entries(ChronoSDK.classes)) $("cls").add(new Option(title,key));
$("cls").value="PRIEST";
function update() {
  const data={id:$("key").value,cls:$("cls").value,text:$("message").value,hp:+$("hp").value,encounter:$("boss").valueAsNumber};
  $("value").textContent=data.hp+"%";
  $("notice").textContent="";
  try {
    project=ChronoSDK.make(data);
    $("code").textContent=project[tab];
    $("preview").textContent=data.text;
    $("condition").textContent=ChronoSDK.classes[data.cls]+" · 生命值 ≤ "+data.hp+"% · "+(data.encounter?"首领 "+data.encounter:"全部战斗");
    $("toc").textContent=project.name+".toc";
  } catch(e) {
    project=null;
    $("code").textContent=$("condition").textContent=$("preview").textContent="";
    $("notice").textContent=e.message;
  }
  $("download").disabled=$("copy").disabled=!project;
}
$("edit").onsubmit=e=>e.preventDefault();
$("edit").oninput=update;
for(const key of ["lua","toc"]) $(key).onclick=()=>{
  tab=key==="toc"?"toc":"code";
  $("lua").setAttribute("aria-pressed",tab==="code");
  $("toc").setAttribute("aria-pressed",tab==="toc");
  update();
};
$("copy").onclick=async()=>{
  try {
    await navigator.clipboard.writeText(project[tab]);
    $("notice").textContent="已复制当前文件";
  } catch {
    const range=document.createRange();
    range.selectNodeContents($("code"));
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    $("notice").textContent="已选中源码，请按 Ctrl+C 复制";
  }
};
$("download").onclick=()=>{
  const a=document.createElement("a");
  a.download=project.name+".zip";
  a.href=URL.createObjectURL(new Blob([extensionZip(project)],{type:"application/zip"}));
  a.click();
  setTimeout(()=>URL.revokeObjectURL(a.href),5000);
};
update();
