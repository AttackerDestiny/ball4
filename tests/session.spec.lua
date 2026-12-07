local Session=assert(loadfile('src/shared/session.lua','t',setmetatable({os={time=function()return 2000 end}},{__index=_G})))()
local file=assert(io.open('src/killer.lua','r'));local source=file:read('*a');file:close()
local recordSource=assert(source:match('(local function recordOutcome.-)\nlocal function webhook'))
local function fixture()
    local stats={totalKills=20,totalStingers=100,giftedKills=3,sessionKills=5,sessionStingers=25,sessionGiftedKills=1,
        startedAt=1000,sessionStartedAt=1000,sessionId='old-session',lastKillEventId='previous',countedEvents={'previous'}}
    local ctx={active=true,writes=0}
    function ctx:alive()return self.active end
    function ctx:id()return 'new-session' end
    function ctx:writeJson(path,value)
        assert(path=='vichop_stats.json');self.writes=self.writes+1
        if self.failWrite then return false end
        self.saved={};for k,v in pairs(value)do self.saved[k]=v end
        return true
    end
    local environment=setmetatable({stats=stats,saveStats=function()return ctx:writeJson('vichop_stats.json',stats)end},{__index=_G})
    local record=assert(load(recordSource..'\nreturn recordOutcome','outcome-statistics','t',environment))()
    return {ctx=ctx,stats=stats,record=record}
end
local count=0
local function test(name,fn)fn();count=count+1;print('ok '..count..' - '..name)end

test('session reset clears total and session counters and saves a new timer',function()
    local f=fixture();local counted=f.stats.countedEvents
    assert(Session.reset(f.ctx,f.stats))
    assert(f.stats.sessionKills==0 and f.stats.sessionStingers==0 and f.stats.sessionGiftedKills==0)
    assert(f.stats.totalKills==0 and f.stats.totalStingers==0 and f.stats.giftedKills==0)
    assert(f.stats.startedAt==2000 and f.stats.sessionStartedAt==2000 and f.stats.updatedAt==2000)
    assert(f.stats.sessionId=='new-session' and f.ctx.saved.sessionId=='new-session')
    assert(f.ctx.saved.sessionKills==0 and f.ctx.saved.startedAt==2000)
    assert(f.ctx.saved.totalKills==0 and f.ctx.saved.totalStingers==0 and f.ctx.saved.giftedKills==0)
    assert(f.stats.countedEvents==counted and f.stats.lastKillEventId=='previous')
end)
test('failed persistence leaves every live counter and the old session intact',function()
    local f=fixture();f.ctx.failWrite=true
    local ok,message=Session.reset(f.ctx,f.stats)
    assert(not ok and message:find('Could not save',1,true))
    assert(f.stats.sessionKills==5 and f.stats.sessionStingers==25 and f.stats.sessionGiftedKills==1)
    assert(f.stats.totalKills==20 and f.stats.totalStingers==100 and f.stats.giftedKills==3)
    assert(f.stats.startedAt==1000 and f.stats.sessionId=='old-session')
end)
test('pending outcomes and server transitions are preserved without resetting',function()
    for _,field in ipairs({'pendingOutcome','teleporting','teleportPreparing'})do
        local f=fixture();f.ctx[field]={eventId='pending'}
        assert(not Session.reset(f.ctx,f.stats))
        assert(f.ctx.writes==0 and f.stats.sessionKills==5 and f.ctx[field])
    end
end)
test('a reset keeps an active hunt and its new result counts once in the new session',function()
    local f=fixture();local claim={eventId='next'};f.ctx.currentClaim=claim
    assert(Session.reset(f.ctx,f.stats));assert(f.ctx.currentClaim==claim)
    assert(f.record({status='killed',eventId='previous',stingers=5,gifted=true,rewardKnown=true}))
    assert(f.stats.totalKills==0 and f.stats.totalStingers==0 and f.stats.sessionKills==0 and f.stats.sessionStingers==0)
    local nextOutcome={status='killed',eventId='next',stingers=8,gifted=true,rewardKnown=true}
    assert(f.record(nextOutcome));assert(f.record(nextOutcome))
    assert(f.stats.totalKills==1 and f.stats.totalStingers==8 and f.stats.giftedKills==1)
    assert(f.stats.sessionKills==1 and f.stats.sessionStingers==8 and f.stats.sessionGiftedKills==1)
end)
print('Passed '..count..' session statistics checks')
