-- Build the window on open and each page on first selection.
local Options={}
local MODE={['Fly above']='fly',['Walk in field']='walk'}
local HARVEST={['2 hours or full growth']='either',['Every 2 hours']='time',['Full growth only']='full'}
local function labelFor(map,value,fallback)
    for label,key in pairs(map)do if key==value then return label end end
    return fallback
end
local function element(control)
    return control and (control.SliderFrame or control.ParagraphFrame or control.DropdownFrame or control.ToggleFrame or control.ButtonFrame)
end
local function change(control,title,description)
    local frame=element(control)
    if not frame then return end
    if title and control._title~=title then frame:SetTitle(title);control._title=title end
    if description and control._description~=description then frame:SetDesc(description);control._description=description end
end
function Options.new(ctx,hud,nectar,performance,ui)
    local application=ctx.env and ctx.env.__VICHOP_APPLICATION
    ctx.config.windy=ctx.config.windy or {enabled=false,minLevel=1,maxLevel=25,maxKills=5,hopDelay=4}
    ctx.config.sprout=ctx.config.sprout or {enabled=false,rarities={},priorityDrops={},walkSpeed=90,onlyPriority=true}
    ctx.config.mondo=ctx.config.mondo or {enabled=false,minutes=15,walkSpeed=90,tokens=true}
    if ctx.role~='app'and application and application.options then
        ctx.options=application.options;return application.options
    end
    local self={controls={},tabs={},library=nil,window=nil,loading=false,alive=true,initializing=false,adjusting=false}
    local function save()
        local good=ctx:saveConfig()
        self.saved=good and 'Saved on this account' or 'Session only · file save unavailable'
    end
    local function callback(fn)
        local page=self.buildingPage
        return function(value)
            if not self.alive or not ctx:alive()or self.initializing or self.adjusting or (page and not self.pageReady[page]) then return end
            fn(value);save();self:refresh()
        end
    end
    self.pageBuilders,self.pageReady,self.pageQueued,self.pageQueue={},{},{},{}
    function self:loadPage(key)
        if not self.alive or self.pageReady[key] or self.pageQueued[key] or not self.pageBuilders[key] then return end
        self.pageQueued[key]=true
        table.insert(self.pageQueue,key)
        if self.pageWorker then return end
        self.pageWorker=true
        ctx:spawn('ui:pages',function(token)
            while token.alive() and self.alive and #self.pageQueue>0 do
                local nextKey=table.remove(self.pageQueue,1)
                self.buildingPage=nextKey
                local ok,err=pcall(self.pageBuilders[nextKey])
                self.buildingPage=nil
                if not token.alive() or not self.alive then break end
                self.pageReady[nextKey]=ok
                self.pageQueued[nextKey]=nil
                if not ok then
                    self.lastError=tostring(err):sub(1,600)
                    warn('[Vichop] Page could not open: '..nextKey)
                end
                self:resize();self:refresh()
            end
            self.pageWorker=false
        end)
    end
    function self:selectPage(key)
        local page=self.tabs[key]
        if page then page:Select();self:loadPage(key) end
    end
    function self:resize()
        if not self.window then return end
        local camera=workspace.CurrentCamera
        local viewport=camera and camera.ViewportSize or Vector2.new(800,600)
        local layout=ui.layout(viewport.X,viewport.Y)
        self.layout=layout
        self.window.MinSize=Vector2.new(math.min(280,layout.width),math.min(220,layout.height))
        self.window.MaxSize=Vector2.new(1000,900)
        self.window:SetSize(UDim2.fromOffset(layout.width,layout.height))
        self.window.UIElements.Main.Position=UDim2.fromScale(.5,.5)
        local parts=self.window.UIElements
        parts.SideBarContainer.Visible=not layout.compact
        parts.SideBarContainer.Size=UDim2.new(0,layout.sidebar,1,-52)
        parts.MainBar.Size=UDim2.new(1,-layout.sidebar,1,-(layout.compact and 110 or 52))
        self.compactTabs.Visible=layout.compact
        if self.library.UIScaleObj then self.library.UIScaleObj.Scale=1 end
        -- Dropdowns open below their labels, with actual 44px choices and scrolling.
        for _,control in pairs(self.controls)do
            if control.UIElements and control.UIElements.Dropdown then
                local selector=control.UIElements.Dropdown
                local frame=control.DropdownFrame.UIElements
                local title=frame.Container:FindFirstChild('TitleFrame')
                if layout.compact then
                    -- Stack the input under its label; preserve a full-width tap target.
                    selector.Parent=frame.Container;selector.LayoutOrder=20
                    selector.AnchorPoint=Vector2.new(0,0);selector.Position=UDim2.new()
                    selector.Size=UDim2.new(1,0,0,44)
                    if title then title.LayoutOrder=1;title.Size=UDim2.new(1,0,0,0)end
                else
                    selector.Parent=frame.Main;selector.AnchorPoint=Vector2.new(1,0)
                    selector.Position=UDim2.new(1,0,0,0);selector.Size=UDim2.fromOffset(190,44)
                    if title then title.Size=UDim2.new(1,-206,0,0)end
                end
            end
        end
    end
    function self:_build()
        self.initializing=true
        ctx:wait(0)
        if not self.alive or not ctx:alive() then return end
        self.library=ui.factory()
        local library=self.library
        local theme={};for k,v in pairs(library.Themes.Dark)do theme[k]=v end
        theme.Name='Vichop Midnight'
        theme.Background=Color3.fromRGB(10,18,24)
        theme.Accent=Color3.fromRGB(17,35,41)
        theme.Dialog=Color3.fromRGB(17,29,37)
        theme.ElementBackground=Color3.fromRGB(19,33,42)
        theme.Text=Color3.fromRGB(231,244,242)
        theme.Icon=Color3.fromRGB(133,181,179)
        theme.Placeholder=Color3.fromRGB(133,158,167)
        theme.Toggle=Color3.fromRGB(100,230,192)
        theme.Slider=theme.Toggle;theme.Primary=theme.Toggle;theme.Checkbox=theme.Toggle
        theme.Outline=Color3.fromRGB(83,126,130)
        theme.TabBackgroundActive=Color3.fromRGB(28,67,65)
        theme.TabBackgroundActiveTransparency=0
        theme.TabBackgroundHover=Color3.fromRGB(22,44,51)
        theme.TabBackgroundHoverTransparency=0
        theme.PanelBackground=theme.Background;theme.PanelBackgroundTransparency=0
        library:AddTheme(theme)
        local viewport=workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(800,600)
        local layout=ui.layout(viewport.X,viewport.Y)
        local window=library:CreateWindow({
            Title='VICHOP',Author=ctx.role~='searcher'and 'Hunt. Maintain. Repeat.'or 'Find the next opportunity.',
            Icon='hexagon',Folder='VichopUI',Theme=theme.Name,
            Size=UDim2.fromOffset(layout.width,layout.height),
            MinSize=Vector2.new(math.min(280,layout.width),math.min(220,layout.height)),
            SideBarWidth=172,Resizable=false,AutoScale=false,Acrylic=false,Transparent=false,
            NewElements=true,HideSearchBar=true,ScrollBarEnabled=false,
            User={Enabled=false},Topbar={Height=52,ButtonsType='Default'},
            OpenButton={Enabled=false},IgnoreAlerts=true,
        })
        self.window=window;self.panel=window.UIElements.Main
        for _,gui in ipairs({library.ScreenGui,library.NotificationGui,library.DropdownGui,library.TooltipGui})do
            if gui then gui.DisplayOrder=1100;gui.ResetOnSpawn=false end
        end
        if library.DropdownGui then library.DropdownGui.DisplayOrder=1200 end
        local function touch(control)
            -- Allow layout and animation work to settle before the next control.
            ctx:wait(0.08)
            if not self.alive or not ctx:alive() then error('Interface closed') end
            local frame=element(control)
            if frame and frame.UIElements and frame.UIElements.Main then
                local main=frame.UIElements.Main
                Instance.new('UISizeConstraint',main).MinSize=Vector2.new(0,64)
            end
            return control
        end
        local function tab(key,title,icon)
            local value=window:Tab({Title=title,Icon=icon,ShowTabTitle=false,Border=false,CustomEmptyPage={Icon='loader',Title='Loading settings�'}})
            self.tabs[key]=value;ctx:wait(0);return value
        end
        local room=ctx.connectRoom and tab('room','Room & accounts','users')or nil
        local overview=tab('overview','Overview','layout-dashboard')
        local combat=ctx.role~='searcher'and tab('combat','Combat','swords')or nil
        local garden=ctx.role~='searcher'and tab('nectar','Nectar saving','sprout')or nil
        local windy=ctx.role~='searcher'and tab('windy','Windy','cloud-lightning')or nil
        local sprout=ctx.role~='searcher'and tab('sprout','Sprouts','sprout')or nil
        local mondo=ctx.role~='searcher'and tab('mondo','Mondo','skull')or nil
        local system=tab('performance','Performance','sliders-horizontal')
        local function card(parent,key,title,desc)
            self.controls[key]=touch(parent:Paragraph({Title=title,Desc=desc}));return self.controls[key]
        end
        local function toggle(parent,key,title,desc,value,fn)
            self.controls[key]=touch(parent:Toggle({Title=title,Desc=desc,Value=value==true,Callback=callback(fn)}))
            return self.controls[key]
        end
        local function dropdown(parent,key,title,desc,values,value,fn,multi)
            self.controls[key]=touch(parent:Dropdown({Title=title,Desc=desc,Values=values,Value=value,Multi=multi==true,AllowNone=false,SearchBarEnabled=#values>5,MenuWidth=250,Callback=callback(fn)}))
            return self.controls[key]
        end
        local function slider(parent,key,title,desc,minimum,maximum,value,fn)
            self.controls[key]=touch(parent:Slider({Title=title,Desc=desc,Step=1,Value={Min=minimum,Max=maximum,Default=tonumber(value)or minimum},Callback=callback(function(number)fn(tonumber(number))end)}))
            return self.controls[key]
        end
        if room then
            self.pageBuilders.room=function()
                room:Section({Title='ONE ROOM. ONE FLEET.',TextSize=12,TextTransparency=.4})
                card(room,'roomInfo','Bring your accounts together','Enter the same room key on Main and every Searcher. Apply the profile to connect.')
                self.controls.roomKey=touch(room:Input({Title='Room key',Desc='A shared name for your fleet. 3–64 characters.',Value=ctx.config.roomKey or '',Placeholder='e.g. my-hive',Callback=callback(function(value)ctx.config.roomKey=tostring(value)end)}))
                dropdown(room,'role','Account role','Main fights reported targets. Searcher finds and reports.',{'Main account','Searcher · search only'},ctx.config.selectedRole=='searcher'and 'Searcher · search only'or 'Main account',function(value)
                    ctx.config.selectedRole=value=='Searcher · search only'and 'searcher'or 'killer'
                end)
                self.controls.connect=touch(room:Button({Title='Join room / apply role',Desc='Connect this account with the saved room and role.',Icon='log-in',Callback=function()
                    if not ctx:alive()then return end
                    local ok,message=ctx.connectRoom()
                    ctx.connectionMessage=message
                    change(self.controls.roomInfo,ok and 'Connected'or 'Could not connect',message)
                    self:refresh()
                end}))
                card(room,'peers','Accounts online','Join a room to see your fleet.')
            end
        end
        self.pageBuilders.overview=function()
            overview:Section({Title='YOUR OPERATIONS',TextSize=12,TextTransparency=.4})
            card(overview,'status','Ready when you are','Your live status appears here.')
            local metricGroup=not layout.compact and overview:Group()or overview
            card(metricGroup,'kills','0','TOTAL KILLS')
            if ctx.role~='searcher'then card(metricGroup,'stingers','0','STINGERS EARNED')end
            card(overview,'session','Session at a glance','Your run is ready.')
            if ctx.role~='searcher' then
                self.controls.resetSession=touch(overview:Button({
                    Title='Reset session',Desc='Clear total and session kills, stingers, gifted kills and the timer.',Icon='rotate-ccw',
                    Callback=function()
                        if not self.alive or not ctx:alive() or self.resetting then return end
                        local runtime=application and application.runtime or ctx
                        if not runtime or not runtime.resetSession then
                            change(self.controls.resetSession,nil,'Start Main account to reset its session.')
                            return
                        end
                        self.resetting=true
                        local _,message=runtime:resetSession()
                        self.resetting=false
                        change(self.controls.resetSession,nil,message)
                        self:refresh()
                    end,
                }))
            end
            for _,key in ipairs({'kills','stingers'})do
                local frame=element(self.controls[key])
                if frame and frame.UIElements.Title then frame.UIElements.Title.TextSize=32 end
        end
        local hero=element(self.controls.status)
        if hero and hero.UIElements.Title then hero.UIElements.Title.TextSize=24 end
        toggle(overview,'running','Run fleet','Turn off to pause automation. Closing this window keeps it running.',not ctx.config.pauseHopping,function(value)
            ctx.config.pauseHopping=not value
            ctx.roomSettingsDirty=true
            if application and application.runtime then
                application.runtime.config.pauseHopping=not value
                if application.runtime.roomRPC then
                    application.runtime:roomRPC({paused=not value,state=application.runtime.state})
                end
            elseif ctx.roomRPC then
                ctx:roomRPC({paused=not value,state=ctx.state})
            end
        end)
        end
        if ctx.role~='searcher'then
            self.pageBuilders.combat=function()
                combat:Section({Title='CHOOSE YOUR APPROACH',TextSize=12,TextTransparency=.4})
                dropdown(combat,'mode','Combat style','Choose airborne safety or movement through the field.',{'Fly above','Walk in field'},labelFor(MODE,ctx.config.killMode,'Fly above'),function(value)
                    if MODE[value]then ctx.config.killMode=MODE[value]end
                end)
                toggle(combat,'dontHop',"Don't hop on Main",'Main waits for reports. Off lets Main search when no reported target is ready.',ctx.config.dontHop~=false,function(value)ctx.config.dontHop=value end)
                card(combat,'combatInfo','Walk with purpose','Collect Token Link, Impale, Rage, Flame Fuel and Precision in that order. Catch personal precise crosshairs and avoid spike warnings.')
                card(combat,'equipment','Dark flames','Dark Scythe is required for dark-flame conversion. Other collectors still dig and collect tokens.')
            end
            self.pageBuilders.windy=function()
                windy:Section({Title='WINDY BEE',TextSize=12,TextTransparency=.4})
                toggle(windy,'windyEnabled','Enable Windy','Main detects Windy, claims a hive, follows it and farms its loot.',ctx.config.windy.enabled,function(value)ctx.config.windy.enabled=value end)
                dropdown(windy,'windyMin','Minimum level','Ignore lower-level targets.',(function()local a={}for i=1,25 do a[#a+1]=tostring(i)end return a end)(),tostring(ctx.config.windy.minLevel),function(value)ctx.config.windy.minLevel=tonumber(value)end)
                dropdown(windy,'windyMax','Maximum level','Ignore higher-level targets.',(function()local a={}for i=1,25 do a[#a+1]=tostring(i)end return a end)(),tostring(ctx.config.windy.maxLevel),function(value)ctx.config.windy.maxLevel=tonumber(value)end)
                dropdown(windy,'windyKills','Max kills per session','Stop after this many Windy kills.',{'1','3','5','10','25'},tostring(ctx.config.windy.maxKills),function(value)ctx.config.windy.maxKills=tonumber(value)end)
                card(windy,'windyNote','Windy behavior','Uses the existing hive claim, bounded travel, walking field combat, token collection and reward tracking.')
            end
            self.pageBuilders.sprout=function()
                sprout:Section({Title='SPROUTS',TextSize=12,TextTransparency=.4})
                toggle(sprout,'sproutEnabled','Enable Sprout farming','Claim a hive, move to the sprout field, and farm the selected drops.',ctx.config.sprout.enabled,function(value)ctx.config.sprout.enabled=value end)
                dropdown(sprout,'sproutRarity','Sprout rarities','Select multiple rarities to search for.',{'Common','Rare','Moon','Gummy','Epic+'},ctx.config.sprout.selectedRarities or {'Rare'},function(value)ctx.config.sprout.selectedRarities=type(value)=='table'and value or {value};ctx.config.sprout.rarities={};for _,v in ipairs(ctx.config.sprout.selectedRarities)do ctx.config.sprout.rarities[v]=1 end end,true)
                dropdown(sprout,'sproutDrop','Priority drops','Select multiple drops; order is preserved as priority.',{'Ticket','Magic Bean','Glitter','Field Dice','Stinger','Bitterberry','Neonberry'},ctx.config.sprout.selectedDrops or {'Ticket'},function(value)ctx.config.sprout.selectedDrops=type(value)=='table'and value or {value};ctx.config.sprout.priorityDrops={};for i,v in ipairs(ctx.config.sprout.selectedDrops)do ctx.config.sprout.priorityDrops[v]=i end end,true)
                dropdown(sprout,'sproutSpeed','WalkSpeed','Walking speed during sprout farming.',{'70','80','90','100','110'},tostring(ctx.config.sprout.walkSpeed),function(value)ctx.config.sprout.walkSpeed=tonumber(value)end)
                toggle(sprout,'sproutOnly','Only selected drops','Ignore every other token until the sprout stops producing drops.',ctx.config.sprout.onlyPriority,function(value)ctx.config.sprout.onlyPriority=value end)
                card(sprout,'sproutNote','Priority list','Each rarity/drop click cycles priority 1 → 2 → 3. Rarity filters can be disabled without clearing priorities.')
            end
            self.pageBuilders.mondo=function()
                mondo:Section({Title='MONDO CHICK',TextSize=12,TextTransparency=.4})
                toggle(mondo,'mondoEnabled','Enable Mondo','Claim a hive, walk Mountain Top and farm safe combat tokens.',ctx.config.mondo.enabled,function(value)ctx.config.mondo.enabled=value end)
                dropdown(mondo,'mondoMinutes','Mondo window','Only search during the first minutes of each hour.',{'5','10','15','20','30'},tostring(ctx.config.mondo.minutes),function(value)ctx.config.mondo.minutes=tonumber(value)end)
                dropdown(mondo,'mondoSpeed','WalkSpeed','Walking speed during Mondo farming.',{'70','80','90','100','110'},tostring(ctx.config.mondo.walkSpeed),function(value)ctx.config.mondo.walkSpeed=tonumber(value)end)
                toggle(mondo,'mondoTokens','Priority combat tokens','Impale, Precision, Crit, Flame Fuel and Rage are prioritized; hazards are avoided.',ctx.config.mondo.tokens~=false,function(value)ctx.config.mondo.tokens=value end)
                card(mondo,'mondoNote','Mondo behavior','Flame Fuel is faced and dug with the equipped collector. Dark flame conversion still requires Dark Scythe.')
            end
            self.pageBuilders.nectar=function()
                if ui.planters then self.planterPanel=ui.planters.new(ctx,garden.UIElements.ContainerFrame,nectar);return end
                garden:Section({Title='PLANTERS',TextSize=12,TextTransparency=.4})
                local config=ctx.config.nectarSaving
                local updatePlanterVisibility
                toggle(garden,'nectar','Auto Planters','Manage the selected planter routine.',config.enabled,function(value)
                    config.enabled=value;if ctx.nectar then ctx.nectar.nextCheck=0 end
                end)
                dropdown(garden,'planterMethod','Method','Choose Nectar, Manual or Cycles.',{'Nectar','Manual','Cycles'},config.method or 'Nectar',function(value)config.method=value;if updatePlanterVisibility then updatePlanterVisibility()end end)
                dropdown(garden,'nectarPriorities','Nectar priorities','Selected nectars are checked in this order.',nectar.names,config.nectars or {config.nectar},function(value)config.nectars=type(value)=='table'and value or {value}end,true)
                local function updateHarvest()
                    config.autoHarvest=config.harvestPercentage or config.harvestTime
                    config.harvest=config.harvestPercentage and (config.harvestTime and 'either'or 'full')or 'time'
                end
                if config.harvestPercentage==nil then config.harvestPercentage=config.harvest~='time' end
                if config.harvestTime==nil then config.harvestTime=config.harvest~='full' end
                toggle(garden,'harvestPercentage','Harvest At Percentage','',config.harvestPercentage,function(value)config.harvestPercentage=value;updateHarvest()end)
                slider(garden,'harvestPercent','Harvest At','Percentage growth.',1,100,config.harvestPercent or 100,function(value)config.harvestPercent=value end)
                toggle(garden,'harvestTime','Harvest After Time','',config.harvestTime,function(value)config.harvestTime=value;updateHarvest()end)
                slider(garden,'harvestHours','Time To Harvest (hours)','',1,6,config.harvestHours or 2,function(value)config.harvestHours=value end)
                toggle(garden,'planterSmoking',"Don't Harvest Smoking",'Wait before harvesting a smoking planter.',config.ignoreSmoking==true,function(value)config.ignoreSmoking=value end)
                toggle(garden,'planterRotation','Rotate nectar fields','Alternate compatible fields after confirmed harvests.',config.rotateFields==true,function(value)config.rotateFields=value end)
                config.minimumHours=config.minimumHours or {}
                config.priorities=config.priorities or {}
                local presets={Blue={'Comforting','Motivating','Satisfying','Refreshing','Invigorating'},Red={'Invigorating','Refreshing','Motivating','Satisfying','Comforting'},White={'Satisfying','Motivating','Refreshing','Comforting','Invigorating'}}
                dropdown(garden,'nectarPreset','Preset','Apply Atlas nectar priorities and minimum hours.',{'Blue','Red','White','Custom'},config.preset or 'Custom',function(value)
                    config.preset=value
                    if not presets[value]then return end
                    config.nectars={}
                    self.adjusting=true
                    for index,name in ipairs(presets[value])do
                        config.nectars[index]=name
                        config.priorities[name]=index
                        config.minimumHours[name]=index<4 and 18 or index==4 and 15 or 10
                        self.controls['nectarPriority'..name]:Set(index)
                        self.controls['nectarMinimum'..name]:Set(config.minimumHours[name])
                        self.controls['farmNectar'..name]:Set(true)
                    end
                    self.controls.nectarPriorities:Select(config.nectars)
                    self.adjusting=false
                end)
                for _,name in ipairs(nectar.names)do
                    local selected=false
                    for _,value in ipairs(config.nectars or {config.nectar})do if value==name then selected=true end end
                    toggle(garden,'farmNectar'..name,'Farm '..name..' Nectar','',selected,function(enabled)
                        local names={}
                        for _,value in ipairs(config.nectars or {config.nectar})do if value~=name then names[#names+1]=value end end
                        if enabled then names[#names+1]=name end
                        config.nectars=names;config.preset='Custom'
                    end)
                    slider(garden,'nectarPriority'..name,name..' Priority','Priority 1 is more important.',1,5,config.priorities[name]or 3,function(value)config.priorities[name]=value;config.preset='Custom' end)
                    slider(garden,'nectarMinimum'..name,name..' Minimum (hours)','',1,24,config.minimumHours[name]or 16,function(value)config.minimumHours[name]=value;config.preset='Custom' end)
                end
                local allFields={}
                for _,list in pairs(nectar.fields)do for _,name in ipairs(list)do allFields[#allFields+1]=name end end
                table.sort(allFields)
                dropdown(garden,'planterBlacklist','Excluded fields','Skip these fields when choosing nectar destinations.',allFields,config.blacklistedFields or {},function(value)config.blacklistedFields=type(value)=='table'and value or {value}end,true)
                config.slots=config.slots or {}
                config.cycles=config.cycles or {}
                local editingGroup=config.method=='Cycles'and 'Cycle 1'or 'Manual'
                local editingIndex=1
                local function editingSlot()
                    local slots=config.slots
                    if editingGroup~='Manual' then
                        local cycle=tonumber(editingGroup:match('%d+'))
                        config.cycles[cycle]=config.cycles[cycle]or {}
                        slots=config.cycles[cycle]
                    end
                    slots[editingIndex]=slots[editingIndex]or {planter='None',field='Dandelion Field'}
                    return slots[editingIndex]
                end
                local function showSlot()
                    local slot=editingSlot()
                    self.adjusting=true
                    self.controls.slotPlanter:Select(slot.planter)
                    self.controls.slotField:Select(slot.field)
                    self.controls.slotHours:Set(slot.harvestHours or 2)
                    self.controls.slotPercent:Set(slot.harvestPercent or 100)
                    self.controls.slotSmoking:Set(slot.ignoreSmoking==true)
                    self.controls.slotPercentage:Set((slot.harvest or config.harvest)~='time')
                    self.controls.slotTime:Set((slot.harvest or config.harvest)~='full')
                    self.controls.slotPlant:Set(slot.autoPlant~=false)
                    self.controls.slotHarvest:Set(slot.autoHarvest~=false)
                    self.adjusting=false
                end
                dropdown(garden,'slotGroup','Edit planter group','Choose Manual or one of five cycles.',{'Manual','Cycle 1','Cycle 2','Cycle 3','Cycle 4','Cycle 5'},editingGroup,function(value)editingGroup=value;showSlot()end)
                dropdown(garden,'slotIndex','Edit planter slot','Each group has three independently saved planter slots.',{'1','2','3'},'1',function(value)editingIndex=tonumber(value);showSlot()end)
                local slot=editingSlot()
                local choices={'None'};for _,name in ipairs(nectar.planters)do choices[#choices+1]=name end
                dropdown(garden,'slotPlanter','Slot planter','Planter type for the selected slot.',choices,slot.planter,function(value)editingSlot().planter=value end)
                dropdown(garden,'slotField','Slot field','Destination for the selected slot.',allFields,slot.field,function(value)editingSlot().field=value end)
                slider(garden,'slotHours','Time To Harvest (hours)','Selected planter slot.',1,16,slot.harvestHours or 2,function(value)editingSlot().harvestHours=value end)
                slider(garden,'slotPercent','Harvest At','Selected planter percentage growth.',1,100,slot.harvestPercent or 100,function(value)editingSlot().harvestPercent=value end)
                toggle(garden,'slotSmoking',"Don't Harvest Smoking",'Selected planter slot.',slot.ignoreSmoking==true,function(value)editingSlot().ignoreSmoking=value end)
                local function slotHarvestMode(percentage,enabled)
                    local value=editingSlot()
                    local mode=value.harvest or config.harvest or 'either'
                    local usePercentage=mode~='time'
                    local useTime=mode~='full'
                    if percentage then usePercentage=enabled else useTime=enabled end
                    value.autoHarvest=usePercentage or useTime
                    value.harvest=usePercentage and (useTime and 'either'or 'full')or 'time'
                end
                toggle(garden,'slotPercentage','Harvest At Percentage','Selected planter slot.',(slot.harvest or config.harvest)~='time',function(value)slotHarvestMode(true,value)end)
                toggle(garden,'slotTime','Harvest After Time','Selected planter slot.',(slot.harvest or config.harvest)~='full',function(value)slotHarvestMode(false,value)end)
                toggle(garden,'slotPlant','Slot auto plant','Place this planter when absent.',slot.autoPlant~=false,function(value)editingSlot().autoPlant=value end)
                toggle(garden,'slotHarvest','Slot auto harvest','Harvest this planter when due.',slot.autoHarvest~=false,function(value)editingSlot().autoHarvest=value end)
                slider(garden,'cycleHours','Cycle Time To Harvest (hours)','',1,6,config.cycleHours or 2,function(value)config.cycleHours=value end)
                dropdown(garden,'nectarType','Nectar','Choose the nectar to preserve.',nectar.names,config.nectar,function(value)
                    local fields=nectar.fields[value]
                    if not fields then return end
                    config.nectar=value
                    config.field=ui.pick(config.field,fields)
                    self.adjusting=true
                    self.controls.field:Refresh(fields)
                    self.controls.field:Select(config.field)
                    self.adjusting=false
                    if ctx.nectar then ctx.nectar.nextCheck=0 end
                end)
                dropdown(garden,'planter','Planters','Select multiple planter types to maintain.',nectar.planters,config.planters or {config.planter},function(value)
                    config.planters=type(value)=='table'and value or {value};config.planter=config.planters[1] or config.planter
                end,true)
                dropdown(garden,'field','Field','Only fields that give your selected nectar are shown.',nectar.fields[config.nectar],config.field,function(value)
                    config.field=ui.pick(value,nectar.fields[config.nectar],config.field)
                end)
                local nectarKeys={'nectarPriorities','harvestHours','harvestPercent','planterSmoking','planterRotation','nectarPreset','planterBlacklist','nectarType','planter','field','harvestPercentage','harvestTime'}
                for _,name in ipairs(nectar.names)do
                    nectarKeys[#nectarKeys+1]='farmNectar'..name
                    nectarKeys[#nectarKeys+1]='nectarPriority'..name
                    nectarKeys[#nectarKeys+1]='nectarMinimum'..name
                end
                local slotKeys={'slotGroup','slotIndex','slotPlanter','slotField','slotHours','slotPlant','slotHarvest','slotPercent','slotSmoking','slotPercentage','slotTime'}
                local function visible(keys,enabled)
                    for _,key in ipairs(keys)do
                        local frame=element(self.controls[key])
                        if frame and frame.UIElements and frame.UIElements.Main then frame.UIElements.Main.Visible=enabled end
                    end
                end
                updatePlanterVisibility=function()
                    local method=config.method or 'Nectar'
                    visible(nectarKeys,method=='Nectar')
                    visible(slotKeys,method~='Nectar')
                    visible({'cycleHours'},method=='Cycles')
                    editingGroup=method=='Cycles'and 'Cycle 1'or 'Manual'
                    self.adjusting=true
                    self.controls.slotGroup:Select(editingGroup)
                    self.adjusting=false
                    showSlot()
                end
                updatePlanterVisibility()
                card(garden,'nectarStatus','Garden status','Waiting for the next check.')
            end
        end
        local search=tab('search','Search settings','scan-search')
        self.pageBuilders.search=function()
            ctx.config.search=ctx.config.search or {minLevel=1,maxLevel=20,onlyGifted=false,maxInServer=5,hopDelay=4}
            toggle(search,'saveFinds','Save finds and keep hopping','Off keeps the Searcher in the target server until Main arrives, for up to 60 seconds.',ctx.config.saveFinds~=false,function(value)ctx.config.saveFinds=value end)
            toggle(search,'sharedSearch',"Use Main's search settings",'Searchers follow the room settings published by Main. Turn off for local filters.',ctx.config.useMainSettings~=false,function(value)ctx.config.useMainSettings=value end)
            local function shared(key,value)ctx.config.search[key]=value;ctx.roomSettingsDirty=true end
            toggle(search,'gifted','Only gifted Vicious Bees','Report only a target positively identified as gifted.',ctx.config.search.onlyGifted,function(value)shared('onlyGifted',value)end)
            local levels={};for i=1,20 do levels[#levels+1]=tostring(i)end
            dropdown(search,'minLevel','Minimum level','Lower bound for reported targets.',levels,tostring(ctx.config.search.minLevel),function(value)
                local level=tonumber(value);if level then shared('minLevel',level);if ctx.config.search.maxLevel<level then shared('maxLevel',level);self.controls.maxLevel:Select(tostring(level))end end
            end)
            dropdown(search,'maxLevel','Maximum level','Upper bound for reported targets.',levels,tostring(ctx.config.search.maxLevel),function(value)
                local level=tonumber(value);if level then shared('maxLevel',level);if ctx.config.search.minLevel>level then shared('minLevel',level);self.controls.minLevel:Select(tostring(level))end end
            end)
            dropdown(search,'population','Max in server','Prepare destinations below this player count.',{'2','3','4','5','6'},tostring(ctx.config.search.maxInServer),function(value)local n=tonumber(value);if n then shared('maxInServer',n)end end)
            dropdown(search,'hopDelay','Hop delay','Minimum seconds in an arrival context before the next hop.',{'4','5','6','8','10','15','20','30'},tostring(ctx.config.search.hopDelay),function(value)local n=tonumber(value);if n then shared('hopDelay',n)end end)
            card(search,'searchNote','Room settings','Main publishes these filters to its room. Local Searcher overrides stay on this account.')
        end
        self.pageBuilders.performance=function()
            system:Section({Title='BUILT FOR LONG RUNS',TextSize=12,TextTransparency=.4})
            slider(system,'walkSpeed','WalkSpeed','Walking speed, capped at 90.',16,90,ctx.config.walkSpeed or 16,function(value)performance:setWalkSpeed(value)end)
            toggle(system,'antiAfk','Anti AFK','Prevent idle disconnection while the client remains responsive.',ctx.config.antiAfk~=false,function(value)ctx.config.antiAfk=value end)
            toggle(system,'autoRejoin','Auto rejoin','Retry after a connection error while Roblox and the executor are still running.',ctx.config.autoRejoin~=false,function(value)
                ctx.config.autoRejoin=value
            end)
            toggle(system,'quality','AFK low quality','Simplified materials, hidden bee visuals, quiet audio and fewer cosmetic effects.',ctx.config.lowQuality~=false,function(value)
                ctx.config.lowQuality=value;performance:apply(value)
            end)
            dropdown(system,'fps','Frame limit','Lower frame limits reduce rendering work while the game stays active.',{'20 FPS','30 FPS','45 FPS','60 FPS'},tostring(tonumber(ctx.config.fpsLimit)or 30)..' FPS',function(value)
                local fps=tonumber(tostring(value):match('^(%d+)'))
                if fps and (fps==20 or fps==30 or fps==45 or fps==60)then ctx.config.fpsLimit=fps;if ctx.config.lowQuality~=false and type(setfpscap)=='function'then pcall(setfpscap,fps)end end
            end)
            card(system,'saved','Preferences','Saved automatically on this Roblox account.')
            card(system,'about','Made for the long run','Clear controls. Quiet automation.\nInterface: WindUI · Footagesus · MIT')
        end
        self.compactTabs=Instance.new('ScrollingFrame')
        self.compactTabs.Name='VichopPages';self.compactTabs.Position=UDim2.fromOffset(12,56)
        self.compactTabs.Size=UDim2.new(1,-24,0,48);self.compactTabs.BackgroundTransparency=1
        self.compactTabs.BorderSizePixel=0;self.compactTabs.ScrollBarThickness=0
        self.compactTabs.AutomaticCanvasSize=Enum.AutomaticSize.X;self.compactTabs.CanvasSize=UDim2.new()
        self.compactTabs.ScrollingDirection=Enum.ScrollingDirection.X;self.compactTabs.Parent=window.UIElements.Main
        local list=Instance.new('UIListLayout');list.FillDirection=Enum.FillDirection.Horizontal;list.Padding=UDim.new(0,6);list.Parent=self.compactTabs
        for _,key in ipairs({'room','overview','combat','search','nectar','windy','sprout','mondo','performance'})do
            local page=self.tabs[key]
            if page then
                local button=Instance.new('TextButton')
                button.Name=key;button.Text=key=='nectar'and 'Nectar'or key=='performance'and 'Quality'or key:gsub('^%l',string.upper)
                button.Size=UDim2.fromOffset(key=='overview'and 94 or 82,44)
                button.TextSize=14;button.Font=Enum.Font.GothamMedium
                button.TextColor3=theme.Text;button.BackgroundColor3=theme.ElementBackground;button.BorderSizePixel=0
                button.Parent=self.compactTabs
                local corner=Instance.new('UICorner');corner.CornerRadius=UDim.new(0,10);corner.Parent=button
                ctx:connect('ui:page:'..key,button.Activated,function()self:selectPage(key)end)
            end
        end
        self:resize()
        local camera=workspace.CurrentCamera
        if camera then ctx:connect('ui:viewport',camera:GetPropertyChangedSignal('ViewportSize'),function()self:resize()end)end
        window.TabModule:OnChange(function(index)
            window.CurrentTab=index
            for key,page in pairs(self.tabs) do if page.Index==index then self:loadPage(key);break end end
        end)
        self.initializing=false
        self:selectPage(room and not ctx.config.unifiedConnected and 'room' or 'overview')
        window:OnClose(function()if ctx:alive()and hud.window then hud.window.Visible=true end end)
        self.initializing=false;self:refresh()
        hud.window.Visible=false
    end
    function self:refresh()
        if not self.window or self.window.Closed or not self.alive then return end
        local stats=hud.stats or ctx.stats or {}
        change(self.controls.status,(hud.state or ctx.state or 'READY'):gsub('_',' '),hud.detail or ctx.detail or 'Ready')
        change(self.controls.kills,tostring(stats.totalKills or 0),ctx.role~='searcher'and 'TOTAL KILLS'or 'SEARCHER READY')
        change(self.controls.stingers,tostring(stats.totalStingers or 0),'STINGERS EARNED')
        local uptime=math.max(0,os.time()-(tonumber(stats.startedAt)or hud.startedAt or os.time()))
        local time=string.format('%02dh %02dm',math.floor(uptime/3600),math.floor(uptime/60)%60)
        change(self.controls.session,'This session',ctx.role~='searcher'and (tostring(stats.sessionKills or 0)..' kills  ·  '..tostring(stats.sessionStingers or 0)..' stingers  ·  '..time)or ('Fleet '..tostring(ctx.activeSearchers or '—')..' online  ·  '..time))
        change(self.controls.nectarStatus,'Garden status',ctx.nectar and ctx.nectar.status or 'Disabled')
        local roomState=ctx.roomState
        if roomState then
            local lines={}
            for _,peer in ipairs(roomState.peers or {})do lines[#lines+1]=(peer.name or 'Account')..'  ·  '..(peer.role=='killer'and 'Main'or 'Searcher')..'  ·  '..(peer.state or 'Ready')end
            change(self.controls.peers,tostring(#(roomState.peers or {}))..' accounts online',#lines>0 and table.concat(lines,'\n')or 'Waiting for the next heartbeat.')
        end
        if ctx.connectionMessage then change(self.controls.roomInfo,'Room & account',ctx.connectionMessage)end
        change(self.controls.saved,'Preferences',self.saved or 'Saved automatically on this Roblox account.')
    end
    function self:open()
        if self.loading or not self.alive then return end
        if self.window then self.window:Open();if self.window.SetToTheCenter then self.window:SetToTheCenter()end;hud.window.Visible=false;self:refresh();return end
        self.loading=true
        ctx:spawn('ui:open',function(token)
            local ok,err=pcall(function()self:_build()end)
            self.loading=false
            if not ok and token.alive()then
                self.lastError=tostring(err):sub(1,600)
                hud.detail='Interface could not open. Re-execute the latest loader.'
                warn('[Vichop] Interface could not open; see runtime options.lastError')
                if self.library then self.library.Creator.DisconnectAll()end
                if self.window then self.window:Destroy();self.window=nil end
                hud.window.Visible=true
            end
        end)
    end
    function self:destroy()
        if not self.alive then return end;self.alive=false
        ctx:cancel('ui:open');ctx:cancel('ui:pages');ctx:disconnect('ui:viewport')
        for key in pairs(self.tabs)do ctx:disconnect('ui:page:'..key)end
        if self.library then self.library.Creator.DisconnectAll()end
        if self.window then self.window:Destroy()end
    end
    ctx:addCleanup(function()self:destroy()end)
    ctx.options=self
    return self
end
return Options
