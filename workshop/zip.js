// Two UTF-8 text files, stored without compression. No filesystem or network access.
function extensionZip(project) {
  if(!/^Chrono_[a-z][a-z0-9_]{2,31}$/.test(project.name)) throw Error("扩展名无效");
  const encode = text=>new TextEncoder().encode(text);
  const le16 = n=>[n&255,n>>>8&255];
  const le32 = n=>[...le16(n),...le16(n>>>16)];
  const local=[], central=[];
  for(const [file,source] of [[project.name+".toc",project.toc],["Hint.lua",project.code]]) {
    const name=encode(project.name+"/"+file),data=encode(source);
    let crc=-1;
    for(const byte of data) {
      crc^=byte;
      for(let i=0;i<8;i++) crc=(crc>>>1)^((crc&1)?0xedb88320:0);
    }
    const meta=[20,0,0,8,0,0,0,0,33,0,...le32(~crc),...le32(data.length),...le32(data.length),...le16(name.length),0,0];
    central.push(80,75,1,2,20,0,...meta,...Array(10).fill(0),...le32(local.length),...name);
    local.push(80,75,3,4,...meta,...name,...data);
  }
  return Uint8Array.from([...local,...central,80,75,5,6,0,0,0,0,2,0,2,0,...le32(central.length),...le32(local.length),0,0]);
}
if(typeof module!=="undefined") module.exports=extensionZip;
