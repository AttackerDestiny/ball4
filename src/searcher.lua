local Core = modules["shared/core"]
local ctx = Core.new("searcher")
if not ctx then return end
local filters=modules["shared/search_settings"]or {get=function()return {minLevel=1,maxLevel=20,onlyGifted=false,maxInServer=6,hopDelay=4}end,accept=function()return true end,gifted=function()return false end}
local performance = modules["shared/performance"] and modules["shared/performance"].new(ctx)
local watcher = modules["shared/monsters"].new(ctx)
local hud = modules["shared/hud"] and modules["shared/hud"].new(ctx) or nil
if hud and modules["shared/options"] then
    modules["shared/options"].new(ctx,hud,nil,performance,{
        factory=modules["vendor/windui"],layout=modules["shared/interface"].layout,pick=modules["shared/interface"].pick,
    })
end
if hud then ctx.onStatus = function(state, detail) hud:update(state, detail, {activeSearchers = ctx.activeSearchers}) end end

local resume = ctx:resume()
local state = {
    currentToken = resume.expectedJobId == game.JobId and resume.reservationToken or nil,
    previousJobId = resume.previousJobId, nextHop = nil, eventId = nil,
    preparing = false, refilling = false, allocationAt = 0, allocationFailures = 0,
    publishId = ctx:id(), publishAt = 0, readyAt = nil, startedAt = os.clock(),
    renewedAt = os.clock(), departed = false, teleportAttempts = 0,
    -- A stale continuation or a redirected teleport must not disable scanning
    -- every subsequent arrival. Acquire the actual server without the old
    -- token; the allocator still rejects visits, occupied leases and targets.
    skipCurrent = false,
}
ctx.searcher = state
local scanSeconds = math.clamp(tonumber(ctx.config.scanSeconds) or 1, 0.5, 10)
local replicationTimeout = math.clamp(tonumber(ctx.config.replicationTimeoutSeconds) or 10, 3, 30)
local serverList = "https://games.roblox.com/v1/games/1537690962/servers/Public?sortOrder=Asc&excludeFullGames=true&limit=100"

local function abandonCurrent()
    -- A lost lease or a target already handed to the killer cannot be restored
    -- by retrying its old reservation. Keep the prepared destination and leave.
    state.currentToken, state.eventId, state.departed = nil, nil, false
    state.skipCurrent, state.allocationAt = true, 0
end

local function cancelDeparture()
    local response, err = ctx:rpc("cancel_depart", {
        jobId = game.JobId, eventId = state.eventId, reservationToken = state.currentToken,
    }, 2)
    if not ctx:alive() then return false end
    if response and response.ok then state.departed = false; return true end
    local reason = response and response.error or err
    if reason == "target_already_claimed" or reason == "reservation_lost" or reason == "reservation_expired" then
        abandonCurrent()
        return true
    end
    return false
end

local function refill(lease)
    if state.refilling or type(lease) ~= "table" or type(lease.token) ~= "string" then return end
    state.refilling = true
    ctx:spawn("discovery", function(token)
        local candidates, cursor, cooldown = {}, tostring(lease.cursor or ""), 0
        -- One elected phone fetches one shared page, rather than every phone fetching pages.
        local url = serverList .. (cursor ~= "" and ("&cursor=" .. ctx.services.HttpService:UrlEncode(cursor)) or "")
        local response, status = ctx:request({Url = url, Method = "GET", Timeout = 10})
        if not token.alive() then state.refilling = false; return end
        if status == 200 then
            local ok, page = pcall(ctx.services.HttpService.JSONDecode, ctx.services.HttpService, response.Body or response.body or "")
            if ok and type(page) == "table" and type(page.data) == "table" then
                for _, server in ipairs(page.data) do
                    if #candidates >= 100 then break end
                    local id, playing, maxPlayers = server.id, tonumber(server.playing), tonumber(server.maxPlayers)
                    if type(id) == "string" and #id == 36 and playing and maxPlayers
                        and playing >= 0 and maxPlayers > playing and id ~= game.JobId then
                        table.insert(candidates, {jobId = id, playing = playing, maxPlayers = maxPlayers})
                    end
                end
                cursor = type(page.nextPageCursor) == "string" and page.nextPageCursor or ""
                cooldown = #candidates == 0 and 2 or 0
            else cooldown = 5 end
        elseif status == 429 then
            cooldown = 30
            for key, value in pairs(response and (response.Headers or response.headers) or {}) do
                if tostring(key):lower() == "retry-after" then cooldown = math.clamp(tonumber(value) or 30, 5, 300) end
            end
        elseif status == 400 then cursor, cooldown = "", 2
        else cooldown = 5 end
        if token.alive() then
            ctx:rpc("discovery", {token = lease.token, candidates = candidates, cursor = cursor, cooldownSeconds = cooldown}, 2)
            if token.alive() then state.allocationAt = math.min(state.allocationAt, os.clock() + 0.1) end
        end
        state.refilling = false
    end)
end

local function prepare()
    if state.preparing or state.nextHop or os.clock() < state.allocationAt or state.departed then return end
    state.preparing = true
    ctx:spawn("allocate", function(token)
        local result, err = ctx:rpc("allocate", {
            requestId = ctx:id(), jobId = game.JobId, previousJobId = state.previousJobId,
            reservationToken = state.currentToken, skipCurrent = state.skipCurrent,
            failedJobId = state.failedJobId, maxInServer=filters.get(ctx).maxInServer,
        })
        if not token.alive() then state.preparing = false; return end
        state.preparing = false
        if result and result.ok then
            state.allocationFailures, state.failedJobId = 0, nil
            state.allocationReason = nil
            state.currentToken = type(result.reservationToken) == "string" and result.reservationToken or nil
            if type(result.jobId) == "string" and type(result.token) == "string" then
                if result.jobId ~= game.JobId and result.jobId ~= state.previousJobId then
                    state.nextHop = {jobId = result.jobId, token = result.token, expiresAt = result.expiresAt}
                    state.teleportAttempts = 0
                else
                    -- Ask the allocator to retire a destination this arrival
                    -- cannot use, instead of silently requesting it forever.
                    state.failedJobId = result.jobId
                    state.allocationReason = "Skipping a repeated server · reserving another destination"
                end
            end
            state.allocationAt = os.clock() + 1 + math.random() * 0.5
            refill(result.refill)
        else
            state.allocationFailures = state.allocationFailures + 1
            state.allocationAt = os.clock() + math.min(10, 0.5 * 2 ^ math.min(4, state.allocationFailures)) + math.random()
            local reason = result and result.error or err
            if reason == "current_server_ineligible" or reason == "reservation_lost" or reason == "reservation_expired" then
                abandonCurrent()
            elseif reason == "departure_pending" then
                -- A previous teleport may have failed after the departure response was lost.
                cancelDeparture()
            end
            ctx:setStatus("RECOVERING", "Waiting for a safe destination")
        end
    end)
end

local function renew()
    if not state.currentToken or state.departed or os.clock() - state.renewedAt < 20 then return end
    state.renewedAt = os.clock()
    local nextHop = state.nextHop
    local response = ctx:rpc("renew", {
        jobId = game.JobId, token = state.currentToken, eventId = state.eventId,
        preparedJobId = nextHop and nextHop.jobId, preparedToken = nextHop and nextHop.token,
    }, 2)
    if not ctx:alive() then return end
    if response and response.ok then
        if nextHop and response.preparedRenewed then nextHop.expiresAt = ctx:now() + 120 end
        if nextHop and response.preparedRenewed == false then state.nextHop = nil end
    elseif response and response.error == "reservation_lost" then
        abandonCurrent()
    end
end

local function hop()
    local nextHop = state.nextHop
    if not nextHop then return end
    local ready = ctx:readyForTeleport()
    if not ready then ctx:setStatus("LOADING", "Waiting for server identity"); return end
    if tonumber(nextHop.expiresAt or 0) <= ctx:now() + 5 then
        -- A lost cancellation response must keep retrying even when the next
        -- destination expires; dropping it while departed would block allocate.
        if state.departed and state.currentToken and not cancelDeparture() then
            ctx:setStatus("RECOVERING", "Restoring departure before reserving another server")
            ctx:wait(1)
            return
        end
        state.nextHop = nil
        return
    end
    if state.holding and state.eventId and not state.departed then
        if os.clock()<(state.holdUntil or 0)then
            if os.clock()<(state.holdPollAt or 0)then return end
            state.holdPollAt=os.clock()+2
            local result=ctx:roomRPC({eventId=state.eventId,jobId=game.JobId,state="WAITING_MAIN"})
            if not result or not result.ok or not result.arrived then
                ctx:setStatus("WAITING_MAIN","Find saved · waiting for Main to arrive")
                return
            end
        end
        state.holding=false
    end
    ctx:setStatus("HOPPING", state.eventId and "Target queued · joining next server" or "Joining next server")
    -- Only a published target needs a slot-release handoff. Empty-server hops
    -- release their previous reservation atomically when the next arrival is acknowledged.
    if state.currentToken and state.eventId and not state.departed then
        local departed = ctx:rpc("depart", {
            jobId = game.JobId, eventId = state.eventId, reservationToken = state.currentToken,
        })
        if not ctx:alive() then return end
        if not departed or (not departed.ok and departed.error ~= "target_already_claimed") then
            cancelDeparture()
            ctx:setStatus("RECOVERING", "Retrying departure acknowledgement")
            ctx:wait(1)
            return
        end
        state.departed = true
    end
    -- Stop accepting late allocation results, without waiting on unrelated discovery HTTP.
    ctx:cancel("allocate")
    state.preparing = false
    local success, failure = ctx:teleport(nextHop.jobId, {reservationToken = nextHop.token})
    if not ctx:alive() then return end
    if success then
        ctx:setStatus("TELEPORTING", "Loading next server")
        while ctx:alive() and ctx.teleporting do ctx:wait(0.1) end
        if not ctx:alive() then return end
        failure = ctx.teleportFailure
    end
    state.teleportAttempts = state.teleportAttempts + 1
    if state.departed and state.currentToken then
        cancelDeparture()
    end
    if state.teleportAttempts >= 3 and not state.departed then
        state.failedJobId, state.nextHop, state.allocationAt = nextHop.jobId, nil, 0
    end
    ctx:setStatus("RECOVERING", "Retrying exact server teleport")
    ctx:wait(type(failure) == "table" and failure.retryDelay or math.min(3, 0.5 * state.teleportAttempts))
end

local function step()
    if ctx.config.pauseHopping or (ctx.config.useMainSettings~=false and ctx.roomSettings and ctx.roomSettings.paused==true) then
        ctx:setStatus("PAUSED", "Fleet paused by Main"); return
    end
    if ctx.tasks["connection:recover"] then return end
    if state.preparing and not ctx.tasks.allocate then state.preparing = false end
    if state.refilling and not ctx.tasks.discovery then state.refilling = false end
    prepare()
    local search=filters.get(ctx)
    ctx.config.minimumHopSeconds=search.hopDelay
    local ready = ctx:readyForTeleport()
    if not state.readyAt and watcher:ready() then state.readyAt = os.clock() end
    local model, humanoid, level = watcher:get()
    if model and not filters.accept(model,level,search)then model,humanoid=nil,nil end
    if model and humanoid and state.currentToken and not state.eventId and os.clock() >= state.publishAt then
        ctx:setStatus("SPAWNED", "Live Vicious Bee found")
        local result, err = ctx:rpc("publish", {
            requestId = state.publishId, jobId = game.JobId, reservationToken = state.currentToken, level = level,
            -- An open player slot lets Main claim immediately even if this
            -- phone's next teleport or loading state stalls afterward.
            gifted=filters.gifted(model),hold=#ctx.services.Players:GetPlayers()<6,
        })
        if not ctx:alive() then return end
        if result and result.ok then
            state.eventId = result.eventId
            state.holding=ctx.config.saveFinds==false and #ctx.services.Players:GetPlayers()<6
            state.holdUntil=os.clock()+60
        else
            local reason = result and result.error or err
            if reason == "reservation_lost" or reason == "reservation_expired" or reason == "target_owned" then
                abandonCurrent()
            else state.publishAt = os.clock() + 1 end
            ctx:setStatus("RECOVERING", "Saving live target")
        end
    end
    local scanned = watcher:ready() and state.readyAt and os.clock() - state.readyAt >= scanSeconds
    local notReplicated = ready and os.clock() - state.startedAt >= replicationTimeout
    if state.nextHop and ready and (state.eventId or ((scanned or notReplicated) and not model)) then
        hop()
    elseif state.nextHop and ready and state.skipCurrent and (watcher:ready() or notReplicated) then
        hop()
    else
        renew()
        if not ready then
            ctx:setStatus("LOADING", "Letting the new server finish loading")
        elseif not watcher:ready() then
            ctx:setStatus("LOADING", "Waiting for monster replication · destination prepared")
        elseif not state.eventId then
            if state.allocationReason then
                ctx:setStatus("RECOVERING", state.allocationReason)
            else
                ctx:setStatus(state.nextHop and "SCANNING" or "PREPARING", state.nextHop and "Scanning · next server reserved" or "Waiting for shared server pool")
            end
        end
    end
    if hud then hud:update(ctx.state, ctx.detail, {activeSearchers = ctx.activeSearchers}) end
end

ctx:watchDisconnect(function(token)
    ctx:setStatus("RECOVERING", "Rejoining after connection loss")
    while token.alive() and ctx.config.autoRejoin~=false do
        if state.departed and state.currentToken then
            cancelDeparture()
        end
        local destination = state.departed and state.nextHop or nil
        local jobId = destination and destination.jobId or game.JobId
        local leaseToken = destination and destination.token or state.currentToken
        local success, failure = ctx:teleport(jobId, {reservationToken = leaseToken, rejoin = true})
        if success then
            while token.alive() and ctx.teleporting do ctx:wait(0.1) end
            if not token.alive() then return end
            failure = ctx.teleportFailure
        end
        ctx:wait(type(failure) == "table" and failure.retryDelay or 2)
    end
end)

ctx:spawn("controller", function(token)
    while token.alive() do
        local ok, err = pcall(step)
        if not ok and token.alive() then
            ctx:reportError("controller", err)
            ctx:wait(1)
        end
        ctx:wait(0.1)
    end
end)
