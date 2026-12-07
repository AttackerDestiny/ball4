-- Compact native controls avoid constructing a separate WindUI menu for every row.
local Panel={}
function Panel.new(ctx,parent,nectar)
    local self={controls={},refreshers={},serial=0}
    local config=ctx.config.nectarSaving
    config.priorities=config.priorities or {};config.minimumHours=config.minimumHours or {}
    config.planters=config.planters or {config.planter or 'Paper'}
    config.nectars=config.nectars or {config.nectar or 'Comforting'}
    local colors={panel=Color3.fromRGB(17,29,35),header=Color3.fromRGB(27,46,52),row=Color3.fromRGB(31,44,50),text=Color3.fromRGB(222,235,236),accent=Color3.fromRGB(49,121,113)}
    local function make(class,props,owner)
        local object=Instance.new(class)
        for key,value in pairs(props)do object[key]=value end
        object.Parent=owner
        return object
    end
    local function connect(signal,fn)
        self.serial=self.serial+1
        ctx:connect('planters:ui:'..self.serial,signal,function(...)if ctx:alive()then fn(...)end end)
    end
    local function frame(owner,height)
        return make('Frame',{BackgroundTransparency=1,Size=UDim2.new(1,0,0,height or 0),AutomaticSize=height and Enum.AutomaticSize.None or Enum.AutomaticSize.Y},owner)
    end
    local function label(owner,text,height)
        return make('TextLabel',{BackgroundTransparency=1,Size=UDim2.new(1,-8,0,height or 26),Text=text,Font=Enum.Font.Gotham,TextSize=12,TextColor3=colors.text,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true},owner)
    end
    local function button(owner,text,height)
        return make('TextButton',{AutoButtonColor=true,BackgroundColor3=colors.row,BorderSizePixel=0,Size=UDim2.new(1,0,0,height or 28),Text=text,Font=Enum.Font.GothamMedium,TextSize=12,TextColor3=colors.text,TextXAlignment=Enum.TextXAlignment.Left},owner)
    end
    local function stack(owner)
        local f=frame(owner)
        make('UIListLayout',{Padding=UDim.new(0,5),SortOrder=Enum.SortOrder.LayoutOrder},f)
        return f
    end
    local root=frame(parent,100);root.Name='PlanterDashboard';self.root=root
    local left=stack(root);local right=stack(root)
    local function resize()
        local compact=root.AbsoluteSize.X<500
        left.Size=UDim2.new(compact and 1 or .56,compact and 0 or -5,0,0)
        right.Size=UDim2.new(compact and 1 or .44,compact and 0 or -5,0,0)
        right.Position=compact and UDim2.fromOffset(0,left.AbsoluteSize.Y+8)or UDim2.new(.56,5,0,0)
        root.Size=UDim2.new(1,0,0,compact and left.AbsoluteSize.Y+right.AbsoluteSize.Y+8 or math.max(left.AbsoluteSize.Y,right.AbsoluteSize.Y))
    end
    connect(root:GetPropertyChangedSignal('AbsoluteSize'),resize)
    connect(left:GetPropertyChangedSignal('AbsoluteSize'),resize)
    connect(right:GetPropertyChangedSignal('AbsoluteSize'),resize)
    local function section(owner,title)
        local box=stack(owner);box.BackgroundTransparency=0;box.BackgroundColor3=colors.panel
        local heading=button(box,'  '..title..'  v',28);heading.BackgroundColor3=colors.header
        local body=stack(box);make('UIPadding',{PaddingLeft=UDim.new(0,8),PaddingRight=UDim.new(0,8),PaddingBottom=UDim.new(0,8)},body)
        connect(heading.Activated,function()body.Visible=not body.Visible;heading.Text='  '..title..(body.Visible and '  v'or '  >')end)
        return box,body
    end
    local function save()
        if ctx.nectar then ctx.nectar.nextCheck=0 end
        ctx:saveConfig()
    end
    local function refresh()
        for _,fn in ipairs(self.refreshers)do fn()end
        resize()
    end
    self.refresh=refresh
    local function toggle(owner,key,title,get,set)
        local b=button(owner,'',26)
        local box=make('Frame',{BackgroundColor3=colors.header,BorderSizePixel=0,Position=UDim2.fromOffset(5,5),Size=UDim2.fromOffset(16,16)},b)
        local check=make('TextLabel',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text='x',TextColor3=colors.text,TextSize=14,Font=Enum.Font.GothamBold},box)
        local function draw()b.Text='       '..title;check.Visible=get()==true;box.BackgroundColor3=get()and colors.accent or colors.header end
        connect(b.Activated,function()set(not get());save();refresh()end)
        self.controls[key]={object=b,set=function(value)set(value);save();refresh()end}
        table.insert(self.refreshers,draw);draw()
    end
    local activeSlider
    local input=game:GetService('UserInputService')
    local function slider(owner,key,title,min,max,get,set)
        local row=frame(owner,28)
        local track=button(row,'',28)
        local fill=make('Frame',{BackgroundColor3=colors.accent,BorderSizePixel=0,Size=UDim2.fromScale(0,1)},track)
        local caption=label(track,'  '..title,28);caption.Size=UDim2.new(1,-46,1,0)
        local number=make('TextBox',{BackgroundTransparency=1,Position=UDim2.new(1,-44,0,0),Size=UDim2.new(0,40,1,0),Text='',ClearTextOnFocus=false,Font=Enum.Font.GothamMedium,TextSize=12,TextColor3=colors.text},track)
        local function update(value)
            value=math.clamp(math.floor((tonumber(value)or min)+.5),min,max)
            set(value);refresh()
        end
        local function move(x)update(min+(max-min)*math.clamp((x-track.AbsolutePosition.X)/math.max(track.AbsoluteSize.X,1),0,1))end
        connect(track.InputBegan,function(event)
            if event.UserInputType==Enum.UserInputType.MouseButton1 or event.UserInputType==Enum.UserInputType.Touch then activeSlider={event=event,move=move};move(event.Position.X)end
        end)
        connect(number.FocusLost,function()update(number.Text);save()end)
        table.insert(self.refreshers,function()local value=math.clamp(tonumber(get())or min,min,max);fill.Size=UDim2.fromScale((value-min)/(max-min),1);if not number:IsFocused()then number.Text=tostring(value)end end)
        self.controls[key]={object=row,set=function(value)update(value);save()end}
    end
    connect(input.InputChanged,function(event)
        if activeSlider and (event==activeSlider.event or event.UserInputType==Enum.UserInputType.MouseMovement)then activeSlider.move(event.Position.X)end
    end)
    connect(input.InputEnded,function(event)
        if activeSlider and (event==activeSlider.event or event.UserInputType==Enum.UserInputType.MouseButton1)then activeSlider=nil;save()end
    end)
    local function dropdown(owner,key,title,choices,get,set,multi)
        local box=stack(owner);local head=button(box,'',28)
        local menu=make('ScrollingFrame',{Visible=false,BackgroundColor3=colors.row,BorderSizePixel=0,Size=UDim2.new(1,0,0,math.min(#choices*27,162)),CanvasSize=UDim2.new(),AutomaticCanvasSize=Enum.AutomaticSize.Y,ScrollBarThickness=4},box)
        make('UIListLayout',{SortOrder=Enum.SortOrder.LayoutOrder},menu)
        connect(head.Activated,function()menu.Visible=not menu.Visible end)
        table.insert(self.refreshers,function()local value=get();head.Text='  '..title..': '..(multi and tostring(#value)..' selected'or tostring(value))..'  v'end)
        for _,choice in ipairs(choices)do
            local b=button(menu,'',27)
            connect(b.Activated,function()
                if multi then
                    local values={};local found=false
                    for _,v in ipairs(get())do if v==choice then found=true else values[#values+1]=v end end
                    if not found then values[#values+1]=choice end
                    set(values)
                else set(choice);menu.Visible=false end
                save();refresh()
            end)
            table.insert(self.refreshers,function()
                local selected=get()==choice
                if multi then for _,v in ipairs(get())do if v==choice then selected=true end end end
                local caption=choice
                if title=='Allowed Planters'or title=='Planter type'then caption=choice=='Plenty'and 'The Planter Of Plenty'or choice=='None'and 'None'or choice..' Planter' end
                b.Text=(selected and '  [x]  'or '      ')..caption
            end)
        end
        self.controls[key]={object=box,set=function(value)set(value);save();refresh()end}
    end
    local fields={};for _,list in pairs(nectar.fields)do for _,name in ipairs(list)do fields[#fields+1]=name end end;table.sort(fields)
    local _,general=section(left,'Planters')
    toggle(general,'enabled','Auto Planters',function()return config.enabled end,function(v)config.enabled=v end)
    local nectarBox,nectarBody=section(left,'Nectar')
    local manualBox,manualBody=section(left,'Manual planters')
    local cycleBox,cycleBody=section(left,'Cycles')
    dropdown(general,'method','Method',{'Nectar','Manual','Cycles'},function()return config.method or 'Nectar'end,function(v)config.method=v end)
    table.insert(self.refreshers,function()nectarBox.Visible=(config.method or 'Nectar')=='Nectar';manualBox.Visible=config.method=='Manual';cycleBox.Visible=config.method=='Cycles'end)
    toggle(nectarBody,'farmField','Farm In Field',function()return config.farmField end,function(v)config.farmField=v end)
    toggle(nectarBody,'smoking',"Don't Harvest Smoking",function()return config.ignoreSmoking end,function(v)config.ignoreSmoking=v end)
    toggle(nectarBody,'degradation','Ignore Field Degradation',function()return not config.rotateFields end,function(v)config.rotateFields=not v end)
    local presets={Blue={'Comforting','Motivating','Satisfying','Refreshing','Invigorating'},Red={'Invigorating','Refreshing','Motivating','Satisfying','Comforting'},White={'Satisfying','Motivating','Refreshing','Comforting','Invigorating'}}
    dropdown(nectarBody,'preset','Preset',{'Blue','Red','White','Custom'},function()return config.preset or 'Custom'end,function(v)
        config.preset=v
        if presets[v]then config.nectars=table.clone(presets[v]);for i,name in ipairs(presets[v])do config.priorities[name]=i;config.minimumHours[name]=i<4 and 18 or i==4 and 15 or 10 end end
    end)
    dropdown(nectarBody,'planters','Allowed Planters',nectar.planters,function()return config.planters end,function(v)config.planters=v;config.planter=v[1]end,true)
    dropdown(nectarBody,'fields','Allowed Fields',fields,function()
        local allowed={};for _,name in ipairs(fields)do local blocked=false;for _,v in ipairs(config.blacklistedFields or {})do if v==name then blocked=true end end;if not blocked then allowed[#allowed+1]=name end end;return allowed
    end,function(allowed)
        config.blacklistedFields={};for _,name in ipairs(fields)do if not table.find(allowed,name)then config.blacklistedFields[#config.blacklistedFields+1]=name end end
    end,true)
    local function harvestControls(owner,prefix,get,hours)
        local function setCondition(percentage,value)
            local c=get();local p=c.harvest~='time';local t=c.harvest~='full'
            if percentage then p=value else t=value end
            c.autoHarvest=p or t;c.harvest=p and (t and 'either'or 'full')or 'time'
        end
        toggle(owner,prefix..'percentage','Harvest At Percentage',function()return get().autoHarvest~=false and get().harvest~='time'end,function(v)setCondition(true,v)end)
        slider(owner,prefix..'growth','Harvest At',1,100,function()return get().harvestPercent or 100 end,function(v)get().harvestPercent=v end)
        toggle(owner,prefix..'time','Harvest After Time',function()return get().autoHarvest~=false and get().harvest~='full'end,function(v)setCondition(false,v)end)
        slider(owner,prefix..'hours','Time To Harvest (hours)',1,hours,function()return get().harvestHours or 2 end,function(v)get().harvestHours=v end)
    end
    harvestControls(nectarBody,'nectar',function()return config end,6)
    for _,name in ipairs({'Comforting','Motivating','Satisfying','Refreshing','Invigorating'})do
        toggle(nectarBody,name..'enabled','Farm '..name..' Nectar',function()return table.find(config.nectars,name)~=nil end,function(v)
            local index=table.find(config.nectars,name);if index then table.remove(config.nectars,index)end;if v then config.nectars[#config.nectars+1]=name end;config.preset='Custom'
        end)
        slider(nectarBody,name..'priority','Priority',1,5,function()return config.priorities[name]or 3 end,function(v)config.priorities[name]=v;config.preset='Custom'end)
        slider(nectarBody,name..'minimum','Minimum (hours)',1,24,function()return config.minimumHours[name]or 16 end,function(v)config.minimumHours[name]=v;config.preset='Custom'end)
    end
    label(nectarBody,'Priority 1 is more important')
    local cycle=1;local slot=1
    config.slots=config.slots or {};config.cycles=config.cycles or {}
    local function selectedSlot(isCycle)
        local slots=config.slots
        if isCycle then config.cycles[cycle]=config.cycles[cycle]or {};slots=config.cycles[cycle]end
        slots[slot]=slots[slot]or {planter='None',field='Dandelion Field',harvest='either'}
        return slots[slot]
    end
    for _,spec in ipairs({{manualBody,false,'manual'},{cycleBody,true,'cycle'}})do
        local body,isCycle,prefix=spec[1],spec[2],spec[3]
        if isCycle then slider(body,'cycleHours','Cycle Time (hours)',1,6,function()return config.cycleHours or 2 end,function(v)config.cycleHours=v end);dropdown(body,'cycleIndex','Cycle',{'1','2','3','4','5'},function()return tostring(cycle)end,function(v)cycle=tonumber(v)end)end
        dropdown(body,prefix..'slot','Planter',{'1','2','3'},function()return tostring(slot)end,function(v)slot=tonumber(v)end)
        local get=function()return selectedSlot(isCycle)end
        toggle(body,prefix..'plant','Auto Plant',function()return get().autoPlant~=false end,function(v)get().autoPlant=v end)
        toggle(body,prefix..'harvest','Auto Harvest',function()return get().autoHarvest~=false end,function(v)get().autoHarvest=v end)
        local choices={'None'};for _,name in ipairs(nectar.planters)do choices[#choices+1]=name end
        dropdown(body,prefix..'type','Planter type',choices,function()return get().planter end,function(v)get().planter=v end)
        dropdown(body,prefix..'field','Field',fields,function()return get().field end,function(v)get().field=v end)
        harvestControls(body,prefix,get,16)
    end
    local _,timers=section(right,'Planter Timers')
    local timerLabels={};for i=1,3 do timerLabels[i]=label(timers,'Planter '..i..': waiting for data',40)end
    local _,rewards=section(right,'Monthly Rewards')
    label(rewards,'Reward routes are not implemented.',40)
    for _,text in ipairs({'Auto Monthly Rewards','Farm Swirled Wax','Swirled Wax Planters','Farm Caustic Wax','Caustic Wax Planters','Configure Rewards'})do
        local b=button(rewards,'  '..text);b.Active=false;b.AutoButtonColor=false;b.TextTransparency=.55
    end
    local printTimers=button(rewards,'  Print Timers')
    connect(printTimers.Activated,function()for _,item in ipairs(timerLabels)do print('[Ball4] '..item.Text)end end)
    ctx:spawn('planters:ui:timers',function(token)
        while token.alive()and root.Parent do
            local app=ctx.env and ctx.env.__VICHOP_APPLICATION
            local runtime=app and app.runtime or ctx
            local manager=runtime and runtime.nectar
            local plans=manager and manager:read()
            for i,item in ipairs(timerLabels)do
                local p=plans and plans[i]
                if p then
                    local age=manager.saved[p.Type];local seconds=age and math.max(0,(config.harvestHours or 2)*3600-(os.time()-age.plantedAt))
                    local field='Unknown field'
                    local zones=workspace:FindFirstChild('FlowerZones')
                    for _,zone in ipairs(zones and zones:GetChildren()or {})do
                        if zone:IsA('BasePart')then
                            local point=zone.CFrame:PointToObjectSpace(p.Pos)
                            if math.abs(point.X)<=zone.Size.X/2 and math.abs(point.Z)<=zone.Size.Z/2 then field=zone.Name;break end
                        end
                    end
                    item.Text=p.Type..' Planter \u{b7} '..math.floor((p.GrowthPercent or 0)*100)..'% \u{b7} '..(seconds and math.ceil(seconds/60)..'m'or 'age unknown')..' ('..field..')'
                else item.Text='Planter '..i..': '..(plans and 'empty'or 'start Main to read timers')end
            end
            ctx:wait(2)
        end
    end)
    refresh();return self
end
return Panel
