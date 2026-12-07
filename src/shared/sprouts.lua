local Sprouts={}
local RARITIES={['Sage green']='Common',['Light grey metallic']='Rare',['Medium blue']='Moon',Alder='Gummy'}
function Sprouts.new(ctx,fields,travel,walking,hive)
    local self={}
    local function position(model)
        if model:IsA('BasePart')then return model.Position end
        local part=model.PrimaryPart or model:FindFirstChildWhichIsA('BasePart',true)
        return part and part.Position
    end
    function self:step()
        local config=ctx.config.sprout
        if not config or not config.enabled or ctx.teleporting or ctx.recovering then return false end
        local folder=workspace:FindFirstChild('Sprouts')
        local target,zone
        for _,model in ipairs(folder and folder:GetChildren()or {})do
            local point=position(model)
            local rarity=model:GetAttribute('Rarity')or (model:IsA('BasePart')and RARITIES[model.BrickColor.Name])or 'Epic+'
            local allowed=config.rarities and config.rarities[rarity]
            if not allowed then for _,name in ipairs(config.selectedRarities or {'Rare'})do if name==rarity then allowed=true end end end
            if point and allowed then target=model;zone=fields.at(point);break end
        end
        if not target or not zone then return false end
        if not hive.claim(ctx)or not travel.to(ctx,zone.Position+Vector3.new(0,3,0),12)then return false end
        local character=ctx.player.Character
        local humanoid=character and character:FindFirstChildOfClass('Humanoid')
        if not humanoid then return false end
        local speed=humanoid.WalkSpeed
        humanoid.WalkSpeed=math.clamp(tonumber(config.walkSpeed)or 90,16,110)
        local deadline=os.clock()+180
        local lootUntil
        local ok,err=pcall(function()
            while ctx:alive()and config.enabled and not ctx.config.pauseHopping and os.clock()<deadline do
                if not target.Parent then lootUntil=lootUntil or os.clock()+15 end
                if lootUntil and os.clock()>=lootUntil then break end
                ctx:setStatus('SPROUT_FARMING',zone.Name)
                walking:step(zone.Position,{})
                local root=character:FindFirstChild('HumanoidRootPart')
                local best,goal
                for _,data in pairs(walking.eventTokens)do
                    if data.expires>os.clock()and fields.contains(zone,data.position,2)and root then
                        local rank=data.drop and config.priorityDrops and config.priorityDrops[data.drop]
                        if not rank and data.drop then
                            for index,name in ipairs(config.selectedDrops or {'Ticket'})do if name==data.drop then rank=index;break end end
                        end
                        if rank or not config.onlyPriority then
                            local distance=(data.position-root.Position).Magnitude
                            local score=(rank or 100)*10000+distance
                            if distance>3 and (not best or score<best)then best=score;goal=data.position end
                        end
                    end
                end
                if goal then humanoid:MoveTo(goal)end
                ctx:wait(.15)
            end
        end)
        walking:stop();humanoid.WalkSpeed=speed
        if not ok then ctx:reportError('sprouts',err)end
        return true
    end
    return self
end
return Sprouts
