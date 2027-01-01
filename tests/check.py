from pathlib import Path
import sys
assert sys.version_info >= (3,10)
from lupa.lua51 import LuaRuntime
import tempfile, subprocess, zipfile
root=Path(__file__).resolve().parents[1]
vm=LuaRuntime(unpack_returned_tuples=True)
def run(file,*args):
    text=file.read_text('utf-8-sig')
    return vm.execute(text,*args,name=file.name)
run(root/'tests/wow.lua')
for name in ['AzeUI','LiuyueChrono','LiuyueChrono_Talents','LiuyueChrono_Gear','LiuyueChrono_Review']:
    folder=root/name
    ns=vm.table()
    for line in (folder/(name+'.toc')).read_text('utf-8-sig').splitlines():
        if line.endswith('.lua'):
            run(folder/line.replace('\\','/'), name, ns)
    vm.globals().fire('ADDON_LOADED',name)
vm.globals().fire('PLAYER_LOGIN')
run(root/'tests/plans.lua')
vm.execute("""
    local R=LiuyueChrono.Review
    local f=R.New(300,false,650,"训练首领",244)
    local function record(kind)
        R.Event(f,301,301,kind,false,UnitGUID("player"),"test",0,0,
            "Creature-0-1-1-1-19044-1","训练首领",nil,0,49930,"鲜血打击",1,1250,50)
    end
    record("SPELL_CAST_SUCCESS")
    record("SPELL_DAMAGE")
    local fight=R.Finish(f,320,"击杀")
    assert(fight.total==1200 and fight.casts==1)
    assert(R.Store(fight) and R.db.history[1]==fight)
    assert(R.Export(fight):find("训练首领"))
    SlashCmdList.LIUYUECHRONOREVIEW()
    assert(LiuyueChronoReviewWindow:IsShown())
    LiuyueChronoReviewWindow:Hide()
""")
with tempfile.TemporaryDirectory() as td:
    path=Path(td)/'example.zip'
    subprocess.run(['node',root/'tests/sdk.cjs',path],check=True)
    with zipfile.ZipFile(path) as z:
        assert z.testzip() is None
        assert sorted(z.namelist())==['Chrono_priest_guard/Chrono_priest_guard.toc','Chrono_priest_guard/Hint.lua']
        vm.execute("liveAPI=LiuyueChronoAPI; LiuyueChronoAPI={version=1,RegisterHint=function(id,fn) testHint=fn end}")
        vm.execute(z.read('Chrono_priest_guard/Hint.lua').decode('utf8'))
        vm.execute("""
          assert(testHint({enabled=true,combat=true,class='PRIEST',health=35})=='血量较低，注意自保')
          assert(not testHint({enabled=true,combat=true,class='PRIEST',health=36}))
          assert(not testHint({enabled=true,combat=true,class='MAGE',health=35}))
          LiuyueChronoAPI=liveAPI
        """)
subprocess.run(['node',root/'tests/review.cjs'],check=True)
print('PASS generated add-on')
