-- One application owns the interface; role controllers are selected at runtime.
local Bootstrap={}
function Bootstrap.normalize(value)
    if type(value)~='string'then return nil end
    local key=value:match('^%s*(.-)%s*$'):lower()
    if #key<3 or #key>64 or not key:match('^[a-z0-9][a-z0-9 _%-]*$')then return nil end
    return key
end
function Bootstrap.run(settings,modules)
    assert(type(settings)=='table','Load Vichop using the published loader')
    local env=getgenv()
    local continuation=modules['shared/continuation'].install(env,env.__VICHOP_UNIFIED_SOURCE,game.JobId)
    local previous=env.__VICHOP_APPLICATION
    if previous and previous.ctx:alive()and previous.ctx.config.buildId==settings.buildId then previous.options:open();return previous end
    if previous then if previous.runtime then previous.runtime:stop('updated')end;previous.ctx:stop('updated')end
    for _,role in ipairs({'KILLER','SEARCHER'})do local old=env['__VICHOP_'..role..'_RUNTIME'];if old and old.active then old:stop('unified_loader')end end
    local http=game:GetService('HttpService');local players=game:GetService('Players')
    local deadline=os.clock()+30;while not players.LocalPlayer and os.clock()<deadline do task.wait(.1)end
    local player=assert(players.LocalPlayer,'Roblox player did not load')
    local function read(path)
        local good,raw=pcall(readfile,path);if not good then return end
        local decoded,data=pcall(http.JSONDecode,http,raw);return decoded and type(data)=='table'and data or nil
    end
    local path='vichop_app_'..player.UserId..'.json'
    local saved=read(path)or read(path..'.tmp')or read('vichop_config_'..player.UserId..'.json')or {}
    local autostart=saved.unifiedConnected==true
    saved.url,saved.key=settings.url,settings.key
    saved.token=type(saved.token)=='string'and saved.token or http:GenerateGUID(false)..http:GenerateGUID(false)
    saved.buildId=settings.buildId
    saved.selectedRole=saved.selectedRole or(saved.role=='searcher'and 'searcher'or 'killer')
    saved.roomKey=saved.roomKey or ''
    saved.search=saved.search or {minLevel=1,maxLevel=20,onlyGifted=false,maxInServer=5,hopDelay=4}
    saved.windy=saved.windy or {enabled=false,minLevel=1,maxLevel=25,maxKills=5,hopDelay=4}
    saved.sprout=saved.sprout or {enabled=false,rarities={},priorityDrops={},selectedRarities={'Rare'},selectedDrops={'Ticket'},walkSpeed=90,onlyPriority=true}
    saved.mondo=saved.mondo or {enabled=false,minutes=15,walkSpeed=90}
    saved.nectarSaving=saved.nectarSaving or {enabled=false,nectar='Comforting',planter='Paper',planters={'Paper'},field='Dandelion Field',harvest='either'}
    if saved.dontHop==nil then saved.dontHop=true end
    if saved.saveFinds==nil then saved.saveFinds=true end
    if saved.useMainSettings==nil then saved.useMainSettings=true end
    env.VICHOP_CONFIG=saved
    local ctx=assert(modules['shared/core'].new('app'))
    local app={ctx=ctx,continuation=continuation};env.__VICHOP_APPLICATION=app
    ctx:checkpoint('application_started')
    app.performance=modules['shared/performance'].new(ctx)
    app.hud=modules['shared/hud'].new(ctx,{})
    ctx:setStatus('SETUP','Choose a room key and account role')
    app.hud:update(ctx.state,ctx.detail,{})
    local function invoke(name,body)
        for attempt=1,3 do
            local response,status=ctx:request({Url=settings.url..'/rest/v1/rpc/'..name,Method='POST',Headers={['Content-Type']='application/json',apikey=settings.key},Body=http:JSONEncode(body)})
            if status>=200 and status<300 then
                local ok,data=pcall(http.JSONDecode,http,response.Body or response.body or '')
                if ok and type(data)=='table'then return data end
            end
            if status>=400 and status<500 and status~=429 then return {ok=false,error='http_'..status}end
            ctx:wait(attempt)
        end
        return {ok=false,error='network_timeout'}
    end
    function app:connect()
        local room=Bootstrap.normalize(ctx.config.roomKey)
        local role=ctx.config.selectedRole
        if not room then return false,'Use 3–64 letters, numbers, spaces, _ or - for the room key.'end
        if role~='killer'and role~='searcher'then return false,'Choose Main or Searcher.'end
        if not continuation.ready then return false,'Automatic continuation unavailable: '..tostring(continuation.error)end
        if self.connecting then return false,'Already connecting.'end
        if self.runtime and self.runtime.pendingOutcome then return false,'Waiting for the current outcome to finish.'end
        self.connecting=true
        local good,result,detail=pcall(function()
            local identitiesPath='vichop_room_devices_'..player.UserId..'.json'
            local identities=read(identitiesPath)or read(identitiesPath..'.tmp')or {}
            identities[room]=identities[room]or {}
            local identity=identities[room][role]
            if not identity then
                identity={deviceId=http:GenerateGUID(false),token=http:GenerateGUID(false)..http:GenerateGUID(false)}
                identities[room][role]=identity
                assert(ctx:writeJson(identitiesPath,identities),'Cannot persist account identity')
            end
            local joined=invoke('vichop_join_room',{p_setup_key=settings.setupKeys[role],p_role=role,p_device_id=identity.deviceId,p_user_id=tostring(player.UserId),p_token=identity.token,p_room_key=room,p_account_name=player.Name})
            if not joined.ok then return false,'Could not join room: '..tostring(joined.error)end
            local current=ctx.config
            local change=current.roomId~=joined.roomId or current.role~=role
            if change then
                local resumePath='vichop_'..role..'_resume_'..player.UserId..'.json'
                local resume=read(resumePath)or read(resumePath..'.tmp')
                if resume and resume.pendingOutcome then return false,'Previous completion needs recovery before switching rooms.'end
                ctx:writeJson(resumePath,{role=role,savedAt=os.time()})
            end
            if self.runtime then self.runtime:stop('profile_changed')end
            current.role,current.selectedRole,current.roomKey,current.roomId=role,role,room,joined.roomId
            current.token=identity.token;current.url=settings.url;current.key=settings.key
            current.buildId=settings.buildId;current.entryFile='vichop.lua';current.unifiedConnected=true
            local executor=identifyexecutor or getexecutorname
            local ok,name=pcall(executor or function()return ''end)
            local opium=ok and type(name)=='string'and name:lower():find('opiumware',1,true)~=nil
            current.queueOnTeleport=continuation.mode=='queue';current.continuation=continuation.mode
            local source=assert(env.__VICHOP_UNIFIED_SOURCE,'Cached loader source missing')
            local cache='local s='..string.format('%q',source)..';getgenv().__VICHOP_UNIFIED_SOURCE=s;assert(loadstring(s))()'
            assert(pcall(writefile,'vichop.lua',cache),'Cannot cache loader')
            assert(ctx:writeJson('vichop_config_'..player.UserId..'.json',current),'Cannot save role preferences')
            for _,name in ipairs({'killer','searcher'})do assert(pcall(writefile,'vichop_'..name..'_v2.lua',cache),'Cannot cache continuation')end
            ctx:saveConfig();env.VICHOP_CONFIG=current
            modules['roles/'..role]()
            self.runtime=env['__VICHOP_'..role:upper()..'_RUNTIME']
            assert(self.runtime and self.runtime:alive(),'Controller did not start')
            ctx.config=self.runtime.config
            self.runtime.onConfigSaved=function()ctx:saveConfig()end
            ctx.roomSettingsDirty=role=='killer'
            return true,'Joined room '..room..' as '..(role=='killer'and 'Main'or 'Searcher')
        end)
        self.connecting=false
        if not good then return false,'Setup failed; execute the latest loader again.'end
        return result,detail
    end
    ctx.connectRoom=function()return app:connect()end
    app.options=modules['shared/options'].new(ctx,app.hud,modules['shared/nectar'],app.performance,{planters=modules['shared/planter_ui'],factory=modules['vendor/windui'],layout=modules['shared/interface'].layout,pick=modules['shared/interface'].pick})
    ctx:spawn('room:presence',function(t)
        while t.alive()do
            local runtime=app.runtime
            if runtime and runtime:alive()and not runtime.teleporting and not runtime.teleportPreparing then
                local args={jobId=game.JobId,state=runtime.state}
                if runtime.role=='killer'and ctx.roomSettingsDirty then
                    args.settings={minLevel=runtime.config.search.minLevel,maxLevel=runtime.config.search.maxLevel,onlyGifted=runtime.config.search.onlyGifted,maxInServer=runtime.config.search.maxInServer,hopDelay=runtime.config.search.hopDelay,paused=runtime.config.pauseHopping,windy=runtime.config.windy,sprout=runtime.config.sprout,mondo=runtime.config.mondo}
                end
                local result=runtime:roomRPC(args)
                if result and result.ok then
                    ctx.roomState=result;runtime.roomSettings=result.settings
                    if result.settings and type(result.settings.paused)=='boolean' then
                        runtime.config.pauseHopping=result.settings.paused
                        ctx.config.pauseHopping=result.settings.paused
                    end
                    ctx.nectar=runtime.nectar
                    if args.settings then ctx.roomSettingsDirty=false end
                    app.options:refresh()
                end
            end
            ctx:wait(5)
        end
    end)
    ctx:addCleanup(function()if app.runtime then app.runtime:stop('application_closed')end;if env.__VICHOP_APPLICATION==app then env.__VICHOP_APPLICATION=nil end end)
    if autostart and Bootstrap.normalize(ctx.config.roomKey)then
        local ok,message=app:connect();ctx.connectionMessage=message
        if not ok then app.options:open()end
    else app.options:open()end
    return app
end
return Bootstrap.run(settings,modules)
