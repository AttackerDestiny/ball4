-- Decision/ownership checks for new features without using real inventory/remotes.
local nectar=assert(loadfile('src/shared/nectar.lua'))()
local walking=assert(loadfile('src/shared/walking.lua'))()
local count=0
local function test(name,fn)fn();count=count+1;print('ok '..count..' - '..name)end
local function copy(t)local a={}for k,v in pairs(t)do a[k]=v end return a end
local base={enabled=true,nectar='Comforting',planter='Paper',field='Dandelion Field',harvest='either'}
test('nectar selection rejects mismatched fields and unsupported modes',function()
 assert(nectar.validate(base));local c=copy(base);c.field='Cactus Field';assert(not nectar.validate(c));c=copy(base);c.harvest='cycle';assert(not nectar.validate(c));c=copy(base);c.planter='Festive';assert(nectar.validate(c))
end)
test('two-hour and full-growth harvest triggers are independent',function()
 assert(not nectar.due(.9,7199,'either'));assert(nectar.due(.1,7200,'either'));assert(nectar.due(1,10,'either'))
 assert(not nectar.due(1,10,'time'));assert(nectar.due(.1,7200,'time'));assert(not nectar.due(.9,9000,'full'));assert(nectar.due(1,0,'full'))
 assert(not nectar.due(0/0,99999,'either'));assert(not nectar.due(1,0,'cycle'))
end)
test('combat token IDs normalize asset URL forms',function()
 assert(walking.kind('rbxassetid://2319083910')=='impale');assert(walking.kind('http://www.roblox.com/asset/?id=1442700745')=='rage');assert(walking.kind('rbxassetid://4528208186')=='flame');assert(walking.kind('rbxassetid://1472135114')==nil)
end)
local function fixture(plans,inventory,saved)
 local ctx={player={UserId=123},config={nectarSaving=copy(base)},services={},saves={},alive=function()return true end}
 function ctx:readJson()return saved or {}end
 function ctx:writeJson(path,v)self.saves[path]=v;return true end
 local lp={CheckForNearbyHarvestablePlanters=function()end}
 local modules={LocalPlanters=lp,PlanterTypes={Get=function()return {MaxGrowth=7200}end},ClientStatCache={Get=function()return {Eggs=inventory or {PaperPlanter=1}}end}}
 ctx.services.ReplicatedStorage={FindFirstChild=function(_,n)return n end}
 local env=setmetatable({require=function(n)return modules[n]end,debug={getupvalue=function()return plans end},os={clock=function()return 0 end,time=function()return 10000 end}}, {__index=_G})
 local module=assert(loadfile('src/shared/nectar.lua','t',env))()
 return module.new(ctx,{at=function(pos)return {Name=pos}end},{},{}) ,ctx
end
test('only owned selected planter is eligible for harvesting',function()
 local self=fixture({{Type='Paper',IsMine=false,Active=true,GrowthPercent=1,Pos='Dandelion Field'},{Type='Petal',IsMine=true,Active=true,GrowthPercent=1,Pos='Dandelion Field'}})
 local job=self:decision();assert(job and job.action=='plant','other players and other planter types cannot be harvested')
end)
test('full planter harvest is selected without waiting two hours',function()
 local p={Type='Paper',IsMine=true,Active=true,GrowthPercent=1,Pos='Dandelion Field',ActorID=4}
 local self=fixture({p});local job=self:decision();assert(job and job.action=='harvest'and job.planter==p)
end)
test('planter slots and zero inventory prevent planting',function()
 local plans={};for i=1,3 do plans[i]={Type='Petal',IsMine=true,Active=true,GrowthPercent=1,Pos='Dandelion Field'}end
 local self=fixture(plans);assert(self:decision()==nil and self.status:find('occupied'))
 self=fixture({},{});assert(self:decision()==nil and self.status:find('unavailable'))
end)
test('disabled feature makes no data reads or maintenance actions',function()
 local self,ctx=fixture({});ctx.config.nectarSaving.enabled=false
 assert(self:decision()==nil and self.status=='Disabled')
end)
test('wrong nectar on existing selected planter blocks destructive relocation',function()
 local self=fixture({{Type='Paper',IsMine=true,Active=true,GrowthPercent=1,Pos='Cactus Field'}})
 assert(self:decision()==nil and self.status:find('another nectar'))
end)
test('persisted age survives reconnect and growth reset starts a new lifecycle',function()
 local self,ctx=fixture({{Type='Paper',IsMine=true,Active=true,GrowthPercent=.2,Pos='Dandelion Field'}},nil,{Paper={field='Dandelion Field',growth=.15,plantedAt=1000}})
 assert(self:decision().action=='harvest');assert(self.saved.Paper.plantedAt==1000)
 self,ctx=fixture({{Type='Paper',IsMine=true,Active=true,GrowthPercent=.01,Pos='Dandelion Field'}},nil,{Paper={field='Dandelion Field',growth=.9,plantedAt=1000}})
 assert(self:decision()==nil and self.saved.Paper.plantedAt>9000)
end)
print('Passed '..count..' feature decision tests')

test('manual slots fill a later available planter and respect auto plant',function()
 local self,ctx=fixture({}, {PlasticPlanter=1})
 ctx.config.nectarSaving.method='Manual'
 ctx.config.nectarSaving.slots={{planter='Paper',field='Dandelion Field'},{planter='Plastic',field='Clover Field'}}
 local job=self:decision();assert(job and job.config.planter=='Plastic')
 ctx.config.nectarSaving.slots[2].autoPlant=false;assert(self:decision()==nil)
end)
test('cycle transition harvests the old planter before advancing',function()
 local self,ctx=fixture({{Type='Paper',IsMine=true,Active=true,GrowthPercent=.2,Pos='Dandelion Field',ActorID=44}},nil,{cycle=1,cycleStarted=1})
 ctx.config.nectarSaving.method='Cycles';ctx.config.nectarSaving.cycleHours=1
 ctx.config.nectarSaving.cycles={{{planter='Paper',field='Dandelion Field'}},{{planter='Plastic',field='Clover Field'}}}
 local job=self:decision();assert(job and job.action=='harvest'and job.planter.ActorID==44)
 assert(self.saved.cycle==1)
end)
