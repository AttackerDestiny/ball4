local count=0
local function test(name,fn)fn();count=count+1;print('ok '..count..' - '..name)end
local mt={}
local function vec(x,y,z)return setmetatable({X=x,Y=y,Z=z},mt)end
mt.__add=function(a,b)return vec(a.X+b.X,a.Y+b.Y,(a.Z or 0)+(b.Z or 0))end
mt.__sub=function(a,b)return vec(a.X-b.X,a.Y-b.Y,(a.Z or 0)-(b.Z or 0))end
mt.__index=function(v,k)if k=='Magnitude'then return math.sqrt(v.X^2+v.Y^2+(v.Z or 0)^2)end end
local function fixture()
 local clock=0;local tokens={};local callback={};local root={Position=vec(0,3,0),CFrame={}}
 local h={Health=100,AutoRotate=true};function h:MoveTo(p)self.goal=p end
 local tool={count=0};function tool:Activate()self.count=self.count+1 end
 local model={FindFirstChild=function(_,n)if n=='HumanoidRootPart'then return root end end,FindFirstChildOfClass=function(_,n)if n=='Humanoid'then return h elseif n=='Tool'then return tool end end}
 local zone={Name='Field'};local folder={GetChildren=function()return tokens end};local events={FindFirstChild=function(_,n)if n=='LocalFX'then return {OnClientEvent='fx'}end end}
 local ctx={player={UserId=123,Character=model},services={ReplicatedStorage={FindFirstChild=function()return events end}},tasks={},config={}}
 function ctx:connect(n,event,fn)callback[n]=fn end
 function ctx:addCleanup(fn)self.cleanup=fn end
 function ctx:cancel()end
 function ctx:setStatus()end
 local fields={at=function()return zone end,contains=function(_,p)return math.abs(p.X)<40 and math.abs(p.Z)<40 end,clamp=function(_,p)return vec(math.max(-35,math.min(35,p.X)),3,math.max(-35,math.min(35,p.Z)))end}
 local world={FindFirstChild=function(_,n)if n=='Collectibles'then return folder end end}
 local env=setmetatable({workspace=world,Vector3={new=vec},Vector2={new=vec},CFrame={lookAt=function(a,b)return {position=a,look=b}end},os={clock=function()return clock end},typeof=function(v)return getmetatable(v)==mt and 'Vector3'or type(v)end},{__index=_G})
 local module=assert(loadfile('src/shared/walking.lua','t',env))()
 local self=module.new(ctx,fields,{to=function()error('already in field')end})
 local function token(id,pos)
  local part={Position=pos,Parent=folder,IsA=function(_,n)return n=='BasePart'end,FindFirstChild=function()return {Texture='rbxassetid://'..id}end}
  tokens[#tokens+1]=part;callback['walking:tokens'](part);return part
 end
 return {walking=self,ctx=ctx,root=root,h=h,tool=tool,callbacks=callback,token=token,advance=function(t)clock=clock+t end}
end
test('walking prioritizes impale over nearby rage and ignores tokens outside field',function()
 local f=fixture();f.token('2319083910',vec(20,3,0));f.token('1442700745',vec(5,3,0));f.token('2319083910',vec(41,3,0))
 assert(f.walking:step(vec(0,1,0),{}));assert(f.h.goal.X==20);assert(f.tool.count==1)
end)
test('only personal live ordinary flames are faced while digging',function()
 local f=fixture();local fx=f.callbacks['walking:flames']
 fx('LocalFlames',{A='N',PID=999,P=vec(0,1,8),T=4,D=false});f.walking:step(vec(0,1,0),{});assert(f.h.AutoRotate)
 fx('LocalFlames',{A='N',PID=123,P=vec(0,1,10),T=4,D=false});f.advance(.7);f.walking:step(vec(0,1,0),{})
 assert(not f.h.AutoRotate and f.root.CFrame.look.Z==10 and f.tool.count==2)
 f.advance(5);f.walking:step(vec(0,1,0),{});assert(f.h.AutoRotate and next(f.walking.flames)==nil)
end)
test('dark flame updates prevent needless facing of an already converted flame',function()
 local f=fixture();local p=vec(0,1,10);f.callbacks['walking:flames']('LocalFlames',{A='N',PID=123,P=p,T=4,D=true})
 f.walking:step(vec(0,1,0),{});assert(f.h.AutoRotate and f.root.CFrame.look==nil)
end)
test('hazard-blocked token is skipped for a safe movement goal',function()
 local f=fixture();f.token('2319083910',vec(20,3,0))
 local hazard={Position=vec(20,1,0),Size=vec(10,1,10),Parent=true}
 f.walking:step(vec(0,1,0),{[hazard]=0});assert(f.h.goal.X~=20)
end)
test('stopping restores rotation and token removal clears the index',function()
 local f=fixture();local part=f.token('1442700745',vec(10,3,0));f.walking:step(vec(0,1,0),{})
 f.callbacks['walking:removed'](part);assert(f.walking.tokens[part]==nil)
 f.walking:stop();assert(f.h.AutoRotate and f.walking.character==nil and f.h.goal==f.root.Position)
end)
print('Passed '..count..' walking behavior tests')

test('token link outranks a closer impale and precision is recognized',function()
 local f=fixture();f.token('1629547638',vec(30,3,0));f.token('2319083910',vec(5,3,0))
 f.walking:step(vec(0,1,0),{});assert(f.h.goal.X==30)
end)
test('personal precise crosshairs are followed until touched',function()
 local f=fixture();local fx=f.callbacks['walking:crosshairs']
 fx('LocalTargetPracticeBeam',{Action='Make',ID=1,Player=f.ctx.player,Pos=vec(12,3,0)})
 f.walking:step(vec(0,1,0),{});assert(f.h.goal.X==12)
 fx('LocalTargetPracticeBeam',{Action='Touch',ID=1});assert(f.walking.crosshairs[1].touched);f.advance(3);f.walking:step(vec(0,1,0),{});assert(next(f.walking.crosshairs)==nil)
end)

test('reachable precise crosshair preempts persistent token-link traffic',function()
 local f=fixture();f.token('1629547638',vec(2,3,0))
 f.callbacks['walking:crosshairs']('LocalTargetPracticeBeam',{Action='Make',ID=2,Player=f.ctx.player,Pos=vec(10,3,0)})
 f.walking:step(vec(0,1,0),{});assert(f.h.goal.X==10)
end)
test('walking avoids a warning disk between the player and a safe token',function()
 local f=fixture();f.token('1629547638',vec(30,3,0))
 local hazard={Position=vec(15,1,0),Size=vec(10,1,10),Parent=true}
 f.walking:step(vec(0,1,0),{[hazard]=0})
 assert(f.h.goal.X~=30)
end)
