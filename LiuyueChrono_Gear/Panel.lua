local slots={{1,"头部"},{2,"颈部"},{3,"肩部"},{15,"背部"},{5,"胸部"},{9,"护腕"},{10,"手套"},
    {6,"腰带"},{7,"腿部"},{8,"脚部"},{11,"戒指"},{12,"戒指"},{13,"饰品"},{14,"饰品"},{16,"主手"},{17,"副手"},{18,"远程"}}
local page=1
SLASH_CHRONOGEAR1="/lygear"
SlashCmdList.CHRONOGEAR=function() page=3-page end
LiuyueChronoAPI.RegisterPanel("equipment","装备检查",function()
    local lines={"已装备    "..page.."/2    /lygear 翻页",""}
    for i=page==1 and 1 or 10,page==1 and 9 or #slots do
        local slot,title=unpack(slots[i])
        local id=GetInventoryItemID("player",slot)
        local name=id and GetItemInfo(id)
        local ability=id and GetItemSpell(id)
        lines[#lines+1]=title.."    "..(name or (id and "#"..id) or "空")..(ability and "    · "..ability or "")
    end
    return table.concat(lines,"\n")
end)
