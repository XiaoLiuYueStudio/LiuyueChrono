"""Build readable release archives from explicit package paths. Python 3.10+."""
from pathlib import Path
from zipfile import ZipFile,ZipInfo,ZIP_DEFLATED
import hashlib,json,re
root=Path(__file__).resolve().parents[1]
out=root/'dist'
out.mkdir(exist_ok=True)
version='1.2.7'
addons=['AzeUI','LiuyueChrono','LiuyueChrono_Review','LiuyueChrono_Gear','LiuyueChrono_Talents']
def sources(name,extensions):
    entries={}
    for f in (root/name).rglob('*'):
        if f.is_symlink(): raise ValueError(f)
        if not f.is_file(): continue
        if f.suffix not in extensions or f.name.startswith('.'): raise ValueError(f)
        entries[f.relative_to(root).as_posix()]=f
    return entries
packages={}
for addon in addons:
    files=sources(addon,{'.lua','.toc','.html','.js'})
    toc=files[addon+'/'+addon+'.toc'].read_text('utf8')
    if addon!='AzeUI': assert '## Version: '+version in toc
    for line in toc.splitlines():
        if line.endswith('.lua'): assert addon+'/'+line.replace('\\','/') in files
    for k,f in files.items():
        text=f.read_text('utf8')
        if f.suffix=='.lua':
            assert not re.search(r'\b(?:loadstring|RunMacroText|CastSpellByName|CastSpellByID|SetBinding|SetCVar|SendChatMessage|SendAddonMessage|SetOverrideBindingClick|_0xDE)\s*\(',text),k
            assert 'SecureActionButtonTemplate' not in text,k
    if addon=='LiuyueChrono_Review':
        files={k:v for k,v in files.items() if v.suffix in {'.toc','.lua'}}
    packages.update(files)
workshop=sources('workshop',{'.json','.html','.css','.js'})
assert json.loads(workshop['workshop/manifest.json'].read_text('utf8'))['version']==version
sdk={**workshop,**sources('AzeUI',{'.lua','.toc'}),**sources('examples',{'.lua','.toc'}),
     'tools/new-addon.cjs':root/'tools/new-addon.cjs','docs/SDK.md':root/'docs/SDK.md','CONTRIBUTING.md':root/'CONTRIBUTING.md'}
hashes=[]
def pack(name,content):
    path=out/(name+'-'+version+'.zip')
    with ZipFile(path,'w') as z:
        for k,f in sorted(content.items()):
            info=ZipInfo(k,date_time=(2027,1,1,0,0,0))
            info.create_system=3
            info.external_attr=0o100644<<16
            z.writestr(info,f.read_bytes(),compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(path) as z:
        assert z.testzip() is None and set(z.namelist())==set(content)
        for k,f in content.items(): assert z.read(k)==f.read_bytes()
    hashes.append(hashlib.sha256(path.read_bytes()).hexdigest()+'  '+path.name)
    print(path.name,len(content),'files')
pack('LiuyueChrono',{**packages,'LiuyueChrono/LICENSE':root/'LICENSE','LiuyueChrono/CHANGELOG.md':root/'CHANGELOG.md'})
pack('LiuyueChrono-SDK',{**sdk,'LICENSE':root/'LICENSE'})
pack('chrono-studio',{**{k.split('/',1)[1]:f for k,f in workshop.items()},'LICENSE':root/'LICENSE'})
(out/'SHA256SUMS').write_text('\n'.join(hashes)+'\n',encoding='ascii',newline='\n')
