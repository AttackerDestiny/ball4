local Nectar=assert(loadfile('src/shared/nectar.lua'))()
local Interface=assert(loadfile('src/shared/interface.lua'))()
local Session=assert(loadfile('src/shared/session.lua'))()
local function fixture(role,application)
 local ctx={role=role or 'killer',config={killMode='fly',nectarSaving={enabled=false,nectar='Comforting',planter='Paper',field='Dandelion Field',harvest='either'}},events={},saves=0,tasks={},cleanups={}}
 if application then ctx.env={__VICHOP_APPLICATION=application} end
 function ctx:alive()return true end
 function ctx:wait()self.yields=(self.yields or 0)+1;return true end
 function ctx:connect(k,_,fn)self.events[k]=fn end
 function ctx:disconnect(k)self.events[k]=nil end
 function ctx:cancel(k)self.tasks[k]=nil end
 function ctx:saveConfig()self.saves=self.saves+1;return true end
 function ctx:addCleanup(fn)self.cleanups[#self.cleanups+1]=fn end
 function ctx:spawn(k,fn)self.tasks[k]=true;fn({alive=function()return true end})end
 local function frame()local title={};return {UIElements={Main={},Container={FindFirstChild=function()return title end}},SetTitle=function(self,v)self.title=v end,SetDesc=function(self,v)self.desc=v end}end
 local tab={}
 function tab:Section()end
 function tab:Group()return self end
 function tab:Select()self.selected=true end
 function tab:Paragraph(c)return {ParagraphFrame=frame(),config=c}end
 function tab:Button(c)return {ButtonFrame=frame(),config=c}end
 function tab:Toggle(c)return {ToggleFrame=frame(),config=c,Set=function()end}end
 function tab:Slider(c)return {SliderFrame=frame(),config=c,Set=function(self,value)self.config.Value.Default=value;self.config.Callback(value)end}end
 function tab:Dropdown(c)
  local v={DropdownFrame=frame(),UIElements={Dropdown={}},config=c}
  function v:Refresh(values)self.values=values end
  function v:Select(value)self.value=value;self.config.Callback(value)end
  return v
 end
 local wnd={UIElements={Main={},MainBar={},SideBarContainer={}}}
 local tabCount=0
 wnd.TabModule={OnChange=function(self,fn)self.changed=fn end}
 function wnd:Tab()tabCount=tabCount+1;local page=setmetatable({Index=tabCount},{__index=tab});function page:Select()self.selected=true;if wnd.TabModule.changed then wnd.TabModule.changed(self.Index)end end;return page end
 function wnd:SetSize(size)self.size=size end
 function wnd:OnClose(fn)self.onClose=fn end
 function wnd:Destroy()self.destroyed=true end
 function wnd:Open()self.Closed=false end
 local calls,disconnects=0,0
 local library={Themes={Dark={}},ScreenGui={},NotificationGui={},DropdownGui={},TooltipGui={},Creator={DisconnectAll=function()disconnects=disconnects+1 end}}
 function library:AddTheme()end
 function library:CreateWindow(config)self.config=config;return wnd end
 local viewport={X=900,Y=700}
 local env=setmetatable({Instance={new=function()return {}end},Color3={fromRGB=function()return {}end},UDim2={fromScale=function(x,y)return {xs=x,ys=y}end,fromOffset=function(x,y)return {width=x,height=y}end,new=function(xs,x,ys,y)return {xscale=xs,x=x,yscale=ys,y=y}end},UDim={new=function()return {}end},Vector2={new=function(x,y)return {X=x,Y=y}end},Enum={AutomaticSize={X='X'},ScrollingDirection={X='X'},FillDirection={Horizontal='H'},Font={GothamMedium='M'}},workspace={CurrentCamera={ViewportSize=viewport,GetPropertyChangedSignal=function()return {}end}},warn=function()end},{__index=_G})
 local options=assert(loadfile('src/shared/options.lua','t',env))()
 local perf={apply=function(self,v)self.value=v end}
 local hud={window={Visible=true},state='PAUSED',detail='Ready',stats={totalKills=5,totalStingers=13},startedAt=os.time()}
 local o=options.new(ctx,hud,Nectar,perf,{factory=function()calls=calls+1;return library end,layout=Interface.layout,pick=Interface.pick})
 return {ui=o,ctx=ctx,hud=hud,perf=perf,library=library,wnd=wnd,viewport=viewport,calls=function()return calls end,disconnects=function()return disconnects end}
end
local n=0;local function test(name,fn)fn();n=n+1;print('ok '..n..' - '..name)end
test('library is lazy and repeated opening uses one window',function()
 local f=fixture();assert(f.calls()==0);f.ui:open();assert(f.calls()==1 and f.ui.window and not f.ui.lastError,f.ui.lastError);f.ui:open();assert(f.calls()==1)
end)
test('nectar dropdown refreshes compatible fields and persists selection',function()
 local f=fixture();f.ui:open();f.ui:selectPage('nectar');f.ui.controls.nectarType.config.Callback('Invigorating');assert(f.ctx.config.nectarSaving.nectar=='Invigorating');assert(f.ctx.config.nectarSaving.field=='Clover Field');assert(f.ui.controls.field.values[1]=='Clover Field');assert(f.ctx.saves==1)
end)
test('combat, harvest and frame controls store values rather than cycling',function()
 local f=fixture();f.ui:open();f.ui:selectPage('combat');f.ui:selectPage('nectar');f.ui:selectPage('performance');f.ui.controls.mode.config.Callback('Walk in field');f.ui.controls.harvestTime.config.Callback(false);f.ui.controls.fps.config.Callback('20 FPS');assert(f.ctx.config.killMode=='walk'and f.ctx.config.nectarSaving.harvest=='full'and f.ctx.config.fpsLimit==20)
end)
test('run and quality switches map directly to existing runtime settings',function()
 local f=fixture();f.ui:open();f.ui:selectPage('performance');f.ui.controls.running.config.Callback(false);f.ui.controls.quality.config.Callback(false);assert(f.ctx.config.pauseHopping and f.ctx.config.lowQuality==false and f.perf.value==false)
end)
test('searcher gets overview and performance without killer controls',function()
 local f=fixture('searcher');f.ui:open();assert(f.ui.tabs.overview and f.ui.tabs.performance and not f.ui.tabs.combat and not f.ui.controls.nectar)
end)
test('cleanup disconnects library and rejects stale control callbacks',function()
 local f=fixture();f.ui:open();f.ui:selectPage('combat');f.ui:destroy();assert(f.wnd.destroyed and f.disconnects()==1);local saves=f.ctx.saves;f.ui.controls.mode.config.Callback('Walk in field');assert(f.ctx.saves==saves)
end)
test('portrait and landscape layouts fit without shrinking tap targets',function()
 for _,size in ipairs({{360,800},{800,360},{1280,720},{320,568}})do local l=Interface.layout(size[1],size[2]);assert(l.width<=size[1]-24 and l.height<=size[2]-40 and l.minTap>=44)end
 assert(Interface.layout(360,800).compact and Interface.layout(360,800).sidebar==0);assert(not Interface.layout(1280,720).compact)
end)
test('compact dropdowns stack below labels and restore beside labels on wide layouts',function()
 local f=fixture();f.ui:open();f.ui:selectPage('nectar');local control=f.ui.controls.field
 f.viewport.X=360;f.viewport.Y=800;f.ui:resize()
 assert(control.UIElements.Dropdown.Parent==control.DropdownFrame.UIElements.Container)
 assert(control.UIElements.Dropdown.Size.xscale==1 and control.UIElements.Dropdown.Size.y==44)
 assert(not f.wnd.UIElements.SideBarContainer.Visible and f.ui.compactTabs.Visible)
 f.viewport.X=900;f.viewport.Y=700;f.ui:resize()
 assert(control.UIElements.Dropdown.Parent==control.DropdownFrame.UIElements.Main)
 assert(control.UIElements.Dropdown.Size.width==190 and f.wnd.UIElements.SideBarContainer.Visible)
end)
test('opening builds the visible page, while sidebar selection builds and caches hidden pages',function()
 local f=fixture();f.ui:open()
 assert(f.ui.pageReady.overview and f.ui.controls.status)
 assert(not f.ui.controls.windyMin and not f.ui.controls.planter and not f.ui.controls.fps)
 assert((f.ctx.yields or 0)>0,'UI construction must yield to rendering')
 f.ui.tabs.windy:Select()
 assert(f.ui.pageReady.windy and f.ui.controls.windyMin and not f.ui.controls.planter)
 local control=f.ui.controls.windyMin
 f.ui:selectPage('windy');f.ui:open()
 assert(f.ui.controls.windyMin==control and f.calls()==1)
end)
test('reset session button immediately clears the displayed totals and persists the reset',function()
 local f=fixture();local resets=0
 f.ctx.id=function()return 'new-session' end
 f.ctx.writeJson=function(_,path,stats)assert(path=='vichop_stats.json');f.savedStats=stats;return true end
 f.ctx.resetSession=function(self)resets=resets+1;return Session.reset(self,f.hud.stats) end
 f.ui:open();assert(f.ui.controls.resetSession)
 assert(f.ui.controls.kills.ParagraphFrame.title=='5' and f.ui.controls.stingers.ParagraphFrame.title=='13')
 f.ui.controls.resetSession.config.Callback()
 assert(resets==1 and f.ui.controls.resetSession.ButtonFrame.desc:find('timer reset',1,true))
 assert(f.ui.controls.kills.ParagraphFrame.title=='0' and f.ui.controls.stingers.ParagraphFrame.title=='0')
 assert(f.savedStats.totalKills==0 and f.savedStats.totalStingers==0)
 f.ui:destroy();f.ui.controls.resetSession.config.Callback();assert(resets==1)
end)
test('unified reset uses its active Main runtime and handles an unconnected profile',function()
 local f=fixture('app');f.ui:open();f.ui.controls.resetSession.config.Callback()
 assert(f.ui.controls.resetSession.ButtonFrame.desc:find('Start Main account',1,true))
 local resets=0
 local runtime={resetSession=function()resets=resets+1;return true,'Reset on Main' end}
 local connected=fixture('app',{runtime=runtime});connected.ui:open();connected.ui.controls.resetSession.config.Callback()
 assert(resets==1 and connected.ui.controls.resetSession.ButtonFrame.desc=='Reset on Main')
 local searcher=fixture('searcher');searcher.ui:open();assert(not searcher.ui.controls.resetSession)
end)
print('Passed '..n..' premium interface checks')

test('Atlas preset and sliders update nectar and mode visibility',function()
 local f=fixture();f.ui:open();f.ui:selectPage('nectar')
 f.ui.controls.nectarPreset.config.Callback('Red')
 local c=f.ctx.config.nectarSaving
 assert(c.priorities.Invigorating==1 and c.minimumHours.Invigorating==18 and c.minimumHours.Comforting==10)
 f.ui.controls.harvestPercent.config.Callback(72);assert(c.harvestPercent==72)
 f.ui.controls.planterMethod.config.Callback('Manual')
 assert(f.ui.controls.slotPlanter.DropdownFrame.UIElements.Main.Visible)
 assert(not f.ui.controls.nectarPreset.DropdownFrame.UIElements.Main.Visible)
end)
