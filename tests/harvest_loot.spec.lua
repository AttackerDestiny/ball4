local total=0
local function test(name,fn)fn();total=total+1;print('ok '..total..' - '..name)end
local vector={}
local function vec(x,y,z)return setmetatable({X=x,Y=y,Z=z},vector)end
vector.__sub=function(a,b)return vec(a.X-b.X,a.Y-b.Y,a.Z-b.Z)end
vector.__index=function(v,k)if k=='Magnitude'then return math.sqrt(v.X*v.X+v.Y*v.Y+v.Z*v.Z)end end
local function fixture(options)
 options=options or {}
 local now=0;local callbacks={};local children={};local schedule={};local moved={}
 local folder={ChildAdded='added',ChildRemoved='removed'}
 function folder:GetChildren()local result={}for _,p in ipairs(children)do if p.Parent then result[#result+1]=p end end;return result end
 local root={Position=vec(0,3,0),Parent=true}
 local humanoid={Health=100}
 function humanoid:MoveTo(point)self.goal=point;moved[#moved+1]=point;if not options.blocked then root.Position=point end end
 local character={FindFirstChild=function()return root end,FindFirstChildOfClass=function()return humanoid end}
 local events={FindFirstChild=function()return {OnClientEvent='event'}end}
 local ctx={config={nectarSaving={enabled=true}},player={Character=character},services={ReplicatedStorage={FindFirstChild=function()return events end}}}
 function ctx:connect(name,signal,fn)callbacks[name]={signal=signal,fn=fn}end
 function ctx:disconnect(name)callbacks[name]=nil end
 function ctx:alive()return now<60 end
 function ctx:setStatus()end
 local function signal(name,...)
  for _,entry in pairs(callbacks)do if entry.signal==name then entry.fn(...)end end
 end
 local function part(x,icon)
  local p={Position=vec(x,3,0),Parent=folder,IsA=function(_,kind)return kind=='BasePart'end,FindFirstChild=function()return {Texture='rbxassetid://'..(icon or '999')}end}
  children[#children+1]=p;signal('added',p);return p
 end
 function ctx:wait(seconds)
  now=now+seconds
  for _,job in ipairs(schedule)do if not job.done and now>=job.at then job.done=true;job.fn()end end
  if options.pause and now>=options.pause then self.config.pauseHopping=true end
  for _,p in ipairs(children)do
   if p.Parent and not options.stale and (p.Position-root.Position).Magnitude<3 then p.Parent=nil;signal('removed',p)end
  end
  return self:alive()
 end
 if options.baseline then part(options.baseline)end
 local env=setmetatable({workspace={FindFirstChild=function()return folder end},Vector3={new=vec},typeof=function(value)return getmetatable(value)==vector and 'Vector3'or type(value)end,os={clock=function()return now end}}, {__index=_G})
 local Nectar=assert(loadfile('src/shared/nectar.lua','t',env))()
 local collector=Nectar.loot(ctx,{contains=function(_,p)return p.X<50 end},vec(0,3,0),{})
 return {collector=collector,ctx=ctx,callbacks=callbacks,moved=moved,add=function(at,x,icon)schedule[#schedule+1]={at=at,fn=function()part(x,icon)end}end,clock=function()return now end}
end

test('collects delayed drops beyond the old radius and five-second cutoff',function()
 local f=fixture({baseline=10});f.add(.2,40);f.add(7,30)
 local result=f.collector:collect();assert(not result.timedOut and result.remaining==0)
 local forty,thirty,baseline=false,false,false
 for _,p in ipairs(f.moved)do forty=forty or p.X==40;thirty=thirty or p.X==30;baseline=baseline or p.X==10 end
 assert(forty and thirty and not baseline and f.clock()>=10)
 assert(next(f.callbacks)==nil,'temporary listeners must be disconnected')
end)

test('prioritizes token links and ignores drops outside the harvest area',function()
 local f=fixture();f.add(.2,4);f.add(.2,20,'1629547638');f.add(.2,70)
 f.collector:collect();assert(f.moved[1].X==20)
 for _,p in ipairs(f.moved)do assert(p.X~=70)end
end)

test('a stale blocked token cannot stall collection forever',function()
 local f=fixture({blocked=true,stale=true});f.add(.2,20)
 local result=f.collector:collect();assert(f.clock()<45 and result.remaining==1 and not result.timedOut)
 assert(next(f.callbacks)==nil)
end)

test('pause interrupts walking and disconnects every harvest listener',function()
 local f=fixture({pause=1,stale=true});f.add(.2,20)
 local result=f.collector:collect();assert(result.interrupted and f.clock()<2 and next(f.callbacks)==nil)
end)
print('Passed '..total..' planter loot collection tests')
