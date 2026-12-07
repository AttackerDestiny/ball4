-- Explicit nectar/planter maintenance; no automatic nectar or cycle selection.
local Nectar = {}
Nectar.names={'Comforting','Invigorating','Motivating','Refreshing','Satisfying'}
Nectar.planters={'Paper','Ticket','Sticker','Festive','Plastic','Candy','Red Clay','Blue Clay','Tacky','Pesticide','Heat-Treated','Hydroponic','Petal','Plenty'}
Nectar.fields={Comforting={'Dandelion Field','Bamboo Field','Pine Tree Forest'},Invigorating={'Clover Field','Cactus Field','Mountain Top Field','Pepper Patch'},Motivating={'Mushroom Field','Spider Field','Stump Field','Rose Field'},Refreshing={'Blue Flower Field','Strawberry Field','Coconut Field'},Satisfying={'Sunflower Field','Pineapple Patch','Pumpkin Patch'}}
local function has(list,value)for _,v in ipairs(list or {})do if value==v then return true end end return false end
function Nectar.validate(config)
    return type(config)=='table'and has(Nectar.names,config.nectar)and has(Nectar.planters,config.planter)
        and has(Nectar.fields[config.nectar],config.field)and has({'either','time','full'},config.harvest or 'either')
end
function Nectar.due(growth,age,condition)
    growth=tonumber(growth);age=tonumber(age)
    if not growth or growth~=growth or growth<0 or growth>1 then return false end
    if condition~='either'and condition~='time'and condition~='full'then return false end
    return condition~='time'and growth>=1 or condition~='full'and age~=nil and age>=7200
end
local function selection(config)
    local value={}
    for k,v in pairs(config)do value[k]=v end
    return value
end
local function sameSelection(a,b)
    return type(a)=='table'and a.enabled and a.nectar==b.nectar and a.planter==b.planter and a.field==b.field and a.harvest==b.harvest
end
function Nectar.new(ctx,fields,travel,hive)
    local self={nextCheck=os.clock()+8,status='Disabled',path='vichop_nectar_'..ctx.player.UserId..'.json'}
    self.saved=ctx:readJson(self.path)or ctx:readJson(self.path..'.tmp')or {}
    local rs=ctx.services.ReplicatedStorage
    local localPlanters,types,cache
    function self:read()
        if not localPlanters then
            local p=rs:FindFirstChild('LocalPlanters');local t=rs:FindFirstChild('PlanterTypes');local c=rs:FindFirstChild('ClientStatCache')
            if not p or not t or not c then return nil,'Waiting for planter data' end
            local ok,a,b,d=pcall(function()return require(p),require(t),require(c)end)
            if not ok then return nil,'Waiting for planter modules'end
            localPlanters,types,cache=a,b,d
        end
        if not debug or type(debug.getupvalue)~='function'then return nil,'Executor planter inspection unavailable'end
        local ok,plans,second=pcall(debug.getupvalue,localPlanters.CheckForNearbyHarvestablePlanters,1)
        if type(plans)~='table'and type(second)=='table'then plans=second end
        if not ok or type(plans)~='table'then return nil,'Planter data unavailable'end
        local owned={}
        for _,p in pairs(plans)do if type(p)=='table'and p.IsMine and p.Active and not p.Collected then owned[#owned+1]=p end end
        return owned
    end
    function self:singleDecision(config)
        if type(config)~='table'or config.enabled~=true then self.status='Disabled';return end
        if not Nectar.validate(config)then self.status='Choose nectar, planter and matching field';return end
        local plans,err=self:read()
        if not plans then self.status=err;return end
        for _,p in ipairs(plans)do
            if p.Type==config.planter then
                local zone=fields.at(p.Pos)
                if not zone or (config.method~='Manual' and config.method~='Cycles' and not has(Nectar.fields[config.nectar],zone.Name))then self.status='Selected planter is in another nectar field';return end
                if (p.Type=='Ticket' or p.Type=='Sticker' or p.Type=='Festive')and p.GrowthPercent~=1 then return end
                if config.ignoreSmoking and p.Puffshroom then self.status='Waiting for smoking planter';return end
                local previous=self.saved[config.planter]
                local growth=tonumber(p.GrowthPercent)or 0
                local def=types.Get(p.Type)
                if not previous or previous.field~=zone.Name or growth<(tonumber(previous.growth)or 0)-0.02 then
                    previous={field=zone.Name,plantedAt=os.time()-math.floor(growth*(def and def.MaxGrowth or 7200))}
                end
                previous.growth=growth;self.saved[config.planter]=previous;ctx:writeJson(self.path,self.saved)
                local age=math.max(0,os.time()-(tonumber(previous.plantedAt)or os.time()))
                self.status=string.format('%s · %.1f%% · %dm',config.nectar,growth*100,math.floor(age/60))
                if config.autoHarvest~=false and ((config.harvest~='time' and growth>=(tonumber(config.harvestPercent)or 100)/100) or (config.harvest~='full' and age>=(tonumber(config.harvestHours)or 2)*3600))then return {action='harvest',planter=p,config=selection(config)}end
                return
            end
        end
        if config.autoPlant==false then return end
        if #plans>=3 then self.status='All three planter slots are occupied';return end
        local ok,stats=pcall(cache.Get,cache)
        local count=ok and stats and stats.Eggs and tonumber(stats.Eggs[config.planter..'Planter'])or 0
        if count<1 then self.status='Selected planter is unavailable';return end
        return {action='plant',config=selection(config)}
    end
    function self:decision()
        local root=ctx.config.nectarSaving
        if type(root)~='table' or not root.enabled then self.status='Disabled';return end
        local selections={}
        local plans=self:read()
        if not plans then self.status='Waiting for planter data';return end
        if root.method=='Manual' or root.method=='Cycles' then
            local slots=root.slots or {}
            if root.method=='Cycles' then
                local cycle=tonumber(self.saved.cycle)or 1
                slots=(root.cycles or {})[cycle]or {}
                if self.saved.cycleStarted and os.time()-self.saved.cycleStarted>=(tonumber(root.cycleHours)or 2)*3600 then
                    for _,slot in ipairs(slots)do
                        for _,plan in ipairs(plans)do
                            if plan.Type==slot.planter then
                                local value=selection(root)
                                for k,v in pairs(slot)do value[k]=v end
                                value._managed=true
                                if not root.ignoreSmoking or not plan.Puffshroom then
                                    return {action='harvest',planter=plan,config=value}
                                end
                                self.status='Waiting for smoking planter before cycle change';return
                            end
                        end
                    end
                    self.saved.cycle=cycle%5+1;self.saved.cycleStarted=os.time()
                    ctx:writeJson(self.path,self.saved)
                    slots=(root.cycles or {})[self.saved.cycle]or {}
                end
                if not self.saved.cycleStarted then self.saved.cycleStarted=os.time();ctx:writeJson(self.path,self.saved) end
            end
            for _,slot in ipairs(slots)do
                if slot.planter and slot.planter~='None' then
                    local value=selection(root)
                    for k,v in pairs(slot)do value[k]=v end
                    for name,list in pairs(Nectar.fields)do if has(list,value.field)then value.nectar=name end end
                    selections[#selections+1]=value
                end
            end
        else
            local names=root.nectars or {root.nectar}
            local priorities=root.priorities or {}
            local ordered={}
            for index,name in ipairs(names)do ordered[index]=name end
            table.sort(ordered,function(a,b)return (priorities[a]or 99)<(priorities[b]or 99)end)
            names=ordered
            local levels={}
            local buffModule=rs:FindFirstChild('BuffTile')
            if buffModule then
                local ok,buffs=pcall(require,buffModule)
                if ok and type(buffs)=='table' and type(buffs.GetBuffTile)=='function' then
                    for _,name in ipairs(names)do
                        local good,tile=pcall(buffs.GetBuffTile,name..' Nectar')
                        local bg=good and tile and tile.Obj and tile.Obj:FindFirstChild('BG')
                        local bar=bg and bg:FindFirstChild('Bar')
                        levels[name]=bar and bar.Size.Y.Scale*24 or 0
                    end
                end
            end
            for _,name in ipairs(names)do
                for _,planter in ipairs(root.planters or {root.planter})do
                    local value=selection(root);value.nectar=name;value.planter=planter
                    local list=Nectar.fields[name]
                    if list then
                        local occupied=false
                        for _,plan in ipairs(plans)do
                            local zone=fields.at(plan.Pos)
                            if zone and has(list,zone.Name)then occupied=true end
                        end
                        value._skipPlant=(root.nectars and occupied) or (levels[name]or 0)>=(tonumber((root.minimumHours or {})[name])or 16)
                        local last=(self.saved.lastFields or {})[name]
                        value.field=has(list,root.field)and root.field or list[1]
                        if root.blacklistedFields and has(root.blacklistedFields,value.field)then value.field=nil end
                        if not value.field or root.rotateFields and value.field==last then
                            for _,field in ipairs(list)do if field~=last and not has(root.blacklistedFields,field)then value.field=field;break end end
                        end
                        if value.field then selections[#selections+1]=value end
                    end
                end
            end
        end
        for _,value in ipairs(selections)do
            local job=self:singleDecision(value)
            if job and not (job.action=='plant'and value._skipPlant)then job.config._managed=true;return job end
        end
    end
    function self:step()
        if os.clock()<self.nextCheck or ctx.teleporting or ctx.recovering then return false end
        self.nextCheck=os.clock()+15
        local job=self:decision()
        if not job then
            local config=ctx.config.nectarSaving
            if config and config.enabled and config.farmField and ctx.walking and not ctx.config.pauseHopping then
                local plans=self:read()
                for _,plan in ipairs(plans or {})do
                    if has(config.planters or {config.planter},plan.Type)then
                        ctx.walking:step(plan.Pos,{})
                        self.nextCheck=os.clock()+1
                        break
                    end
                end
            end
            return false
        end
        self.busy=true
        local ok,result=pcall(function()
            if not hive.claim(ctx)then self.status='Waiting for a hive';return false end
            local config=job.config;local zone=workspace.FlowerZones:FindFirstChild(config.field)
            local destination=job.planter and job.planter.Pos or zone and zone.Position
            if not destination then self.status='Selected field unavailable';return false end
            ctx:setStatus('NECTAR_SAVING',(job.action=='plant'and 'Planting 'or 'Harvesting ')..config.planter)
            if not travel.to(ctx,destination+Vector3.new(0,3,0),12)then self.status='Approach interrupted';return false end
            if not ctx:alive()or ctx.config.pauseHopping then return false end
            local fresh=self:decision()
            if not fresh or fresh.action~=job.action or fresh.config.planter~=config.planter or fresh.config.field~=config.field then
                self.status='Settings or planter changed; checking again';return false
            end
            local current=self:read();if not current then return false end
            local events=rs:FindFirstChild('Events')
            if job.action=='harvest'then
                local found
                for _,p in ipairs(current)do if p.ActorID==job.planter.ActorID and p.Type==config.planter then found=p;break end end
                if not found then self.status='Planter changed; checking again';return false end
                local remote=events and events:FindFirstChild('PlanterModelCollect')
                if not remote then self.status='Harvest remote unavailable';return false end
                -- Readiness/ownership was verified immediately before this one request.
                remote:FireServer(found.ActorID)
                local deadline=os.clock()+6
                while ctx:alive()and os.clock()<deadline do
                    local plans=self:read();local present=false
                    for _,p in ipairs(plans or {})do if p.ActorID==found.ActorID then present=true end end
                    if plans and not present then
                        self.saved.lastFields=self.saved.lastFields or {};self.saved.lastFields[config.nectar]=config.field
                        self.saved[config.planter]=nil;ctx:writeJson(self.path,self.saved)
                        self.harvests=(self.harvests or 0)+1;self.status='Harvest confirmed; collecting drops'
                        local lootUntil=os.clock()+5
                        while ctx:alive()and os.clock()<lootUntil do
                            local root=ctx.player.Character and ctx.player.Character:FindFirstChild('HumanoidRootPart')
                            local h=ctx.player.Character and ctx.player.Character:FindFirstChildOfClass('Humanoid')
                            local container=workspace:FindFirstChild('Collectibles');local nearest,dist
                            if container and root and h then
                                for _,part in ipairs(container:GetChildren())do
                                    if part:IsA('BasePart')and (part.Position-destination).Magnitude<22 then
                                        local d=(part.Position-root.Position).Magnitude
                                        if not dist or d<dist then nearest,dist=part,d end
                                    end
                                end
                                if nearest then h:MoveTo(nearest.Position)end
                            end
                            ctx:wait(0.3)
                        end
                        self.nextCheck=os.clock()+1;return true
                    end
                    ctx:wait(0.2)
                end
                self.status='Harvest not confirmed; retry later';return false
            end
            if #current>=3 then self.status='Planter slots filled';return false end
            for _,p in ipairs(current)do if p.Type==config.planter then return false end end
            local remote=events and events:FindFirstChild('PlayerActivesCommand')
            if not remote then self.status='Planting remote unavailable';return false end
            remote:FireServer({Name=config.planter=='Plenty'and 'The Planter Of Plenty'or config.planter..' Planter'})
            local deadline=os.clock()+6
            while ctx:alive()and os.clock()<deadline do
                for _,p in ipairs(self:read()or {})do
                    if p.Type==config.planter then
                        self.saved[config.planter]={field=config.field,plantedAt=os.time(),growth=p.GrowthPercent}
                        ctx:writeJson(self.path,self.saved);self.status='Planting confirmed';self.plants=(self.plants or 0)+1;return true
                    end
                end
                ctx:wait(0.2)
            end
            self.status='Planting not confirmed; retry later';return false
        end)
        self.busy=false
        if not ok then self.status='Maintenance failed; retry later';self.lastError=tostring(result):sub(1,160)end
        return true
    end
    ctx.nectar=self
    return self
end
return Nectar
