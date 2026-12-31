local api, presets = LiuyueChronoAPI, LiuyueChrono.TalentPresets
local index=1
SLASH_CHRONOBUILD1="/lybuild"
SlashCmdList.CHRONOBUILD=function(msg)
    local list=presets:ForClass(select(2,UnitClass("player")))
    if #list==0 then return end
    index=((tonumber(msg) or index+1)-1)%#list+1
    if not LiuyueChronoWindow:IsShown() then LiuyueChronoWindow:Show() end
    LiuyueChrono:Print(list[index].name)
end
api.RegisterPanel("builds","天赋对照",function(s)
    local list=presets:ForClass(s.class)
    local p=list[index]
    if not p then return "暂无本职业预设" end
    local ranks,names={},{}
    for tree=1,3 do
        ranks[tree],names[tree]={},{}
        for i=1,GetNumTalents(tree) do
            local name,_,tier,col,rank=GetTalentInfo(tree,i)
            if tier and col then
                local key=(tier-1)*10+col-1
                ranks[tree][key],names[tree][key]=rank,name
            end
        end
    end
    local missing,unknown={},0
    for _,t in ipairs(p.items) do
        local tree,row,col,want=unpack(t)
        local key=row*10+col
        local have=ranks[tree][key]
        if not have then unknown=unknown+1
        elseif have<want then missing[#missing+1]=names[tree][key].." "..have.."/"..want end
    end
    local glyphs={}
    for id in (p.glyphs or ""):gmatch("%d+") do glyphs[#glyphs+1]=GetSpellInfo(tonumber(id)) or id end
    return p.name.."    "..index.."/"..#list.."    /lybuild 切换\n\n雕文    "..table.concat(glyphs,"、")..
        "\n\n尚需加点    "..#missing.."    未识别    "..unknown.."\n"..table.concat(missing,"    ",1,math.min(10,#missing))
end)
