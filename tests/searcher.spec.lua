-- Run with: lua tests/searcher.spec.lua
-- Run the role controller with a simulated scheduler and compact RPC responses.
local function scenario(options)
    options = options or {}
    local now, queue, calls, hops, rpcCounts = 0, {}, {}, {}, {}
    local ctx = {active = true, tasks = {}, config = options.config or {}, services = {}, player = {}, jobId = "current"}
    ctx.services.Players = {GetPlayers = function()
        local players = {};for i=1,(options.population or 4)do players[i]={}end;return players
    end}
    local watcher = {
        ready = function() return not options.noMonsters end,
        get = function() if options.target then return {}, {}, 5 end end,
    }
    local function enqueue(callback) table.insert(queue, {thread = coroutine.create(callback), wake = now}) end
    function ctx:alive() return self.active end
    function ctx:id() return "request" end
    function ctx:now() return 1000 + now end
    function ctx:resume() return options.resume or {} end
    function ctx:readyForTeleport() return true end
    function ctx:setStatus(state, detail) self.state, self.detail = state, detail end
    function ctx:wait(delay) coroutine.yield(delay or 0); return self.active end
    function ctx:cancel(name)
        if self.tasks[name] then self.tasks[name].active = false; self.tasks[name] = nil end
    end
    function ctx:spawn(name, callback)
        local token = {active = true}
        token.alive = function() return self.active and token.active and self.tasks[name] == token end
        self.tasks[name] = token
        enqueue(function()
            if not token.alive() then return end
            callback(token)
            if self.tasks[name] == token then self.tasks[name] = nil end
        end)
        return token
    end
    function ctx:rpc(operation, arguments)
        calls[#calls + 1] = {operation = operation, args = arguments, at = now}
        rpcCounts[operation] = (rpcCounts[operation] or 0) + 1
        if options.rpc then
            local result = options.rpc(operation, arguments, rpcCounts[operation], now, self)
            if result then return result end
        end
        if operation == "allocate" then
            return {ok = true, jobId = "next", token = "prepared-lease", reservationToken = "current-lease", expiresAt = 1120}
        elseif operation == "publish" then return {ok = true, eventId = "event"}
        elseif operation == "depart" then return {ok = true, slotReadyAt = 1003}
        else error("Unexpected RPC: " .. operation) end
    end
    function ctx:teleport(destination, data)
        hops[#hops + 1] = {at = now, calls = #calls, destination = destination}
        if options.teleport then return options.teleport(destination, data, #hops, self) end
        assert(destination == "next" and data.reservationToken == "prepared-lease")
        self.active = false -- destination context takes over after the issued call
        return true
    end
    function ctx:watchDisconnect(callback) self.disconnectRecovery = callback end
    function ctx:reportError(_, err) error(err) end
    local environment = setmetatable({
        modules = {["shared/core"] = {new = function() return ctx end}, ["shared/monsters"] = {new = function() return watcher end}},
        game = {JobId = "current", IsLoaded = function() error("Searchers must not wait for game loading") end},
        os = {clock = function() return now end},
        math = setmetatable({clamp = function(v, lo, hi) return math.min(hi, math.max(lo, v)) end}, {__index = math}),
    }, {__index = _G})
    assert(loadfile("src/searcher.lua", "t", environment))()
    local steps = 0
    while #queue > 0 do
        table.sort(queue, function(a, b) return a.wake < b.wake end)
        local task = table.remove(queue, 1); now = task.wake
        assert(now <= 15, "Searcher did not progress to a hop")
        local ok, delay = coroutine.resume(task.thread); assert(ok, delay)
        if coroutine.status(task.thread) ~= "dead" then task.wake = now + (delay or 0); table.insert(queue, task) end
        steps = steps + 1; assert(steps < 1000, "Searcher scheduler stalled")
    end
    return calls, hops, ctx
end

local count = 0
local function test(name, callback) callback(); count = count + 1; print("ok " .. count .. " - " .. name) end

test("empty-server hop prefetches once and calls teleport without departure RPC", function()
    local calls, hops = scenario()
    assert(#hops == 1 and #calls == 1 and calls[1].operation == "allocate")
    assert(calls[1].at == 0 and hops[1].at >= 1 and hops[1].at < 1.3)
    assert(hops[1].calls == 1)
end)

test("missing monster container allows escape only after bounded replication timeout", function()
    local calls, hops = scenario({noMonsters = true})
    assert(#calls == 1 and #hops == 1)
    assert(hops[1].at >= 10 and hops[1].at < 10.3)
end)

test("live target publishes and acknowledges slot handoff before immediate hop", function()
    local calls, hops = scenario({target = true})
    assert(#calls == 3 and calls[1].operation == "allocate" and calls[2].operation == "publish" and calls[3].operation == "depart")
    assert(calls[3].args.eventId == "event" and calls[3].args.reservationToken == "current-lease")
    assert(#hops == 1 and hops[1].at < 0.3 and hops[1].calls == 3)
end)

test("lost publication lease skips the current target immediately", function()
    local calls, hops = scenario({target = true, rpc = function(operation)
        if operation == "publish" then return {ok = false, error = "reservation_lost"} end
    end})
    assert(#calls == 2 and calls[2].operation == "publish")
    assert(#hops == 1 and hops[1].at < 0.3, "Lost publication authority must not wait for lease renewal")
end)

test("a killer claim during a failed teleport does not strand the searcher", function()
    local calls, hops = scenario({target = true,
        rpc = function(operation, _, count)
            if operation == "cancel_depart" then return {ok = false, error = "target_already_claimed"} end
            if operation == "allocate" and count == 2 then
                return {ok = true, jobId = "replacement", token = "replacement-lease", expiresAt = 1120, currentAccepted = false}
            end
        end,
        teleport = function(destination, data, attempt, ctx)
            if attempt <= 3 then
                assert(destination == "next" and data.reservationToken == "prepared-lease")
                return false, {reason = "teleport_rejected", retryDelay = 0.1}
            end
            assert(destination == "replacement" and data.reservationToken == "replacement-lease")
            ctx.active = false
            return true
        end,
    })
    assert(#hops == 4, "Searcher must abandon the failed destination and allocate another")
    local allocations, departures, publications, cancellations = {}, 0, 0, 0
    for _, call in ipairs(calls) do
        if call.operation == "allocate" then allocations[#allocations + 1] = call.args
        elseif call.operation == "depart" then departures = departures + 1
        elseif call.operation == "publish" then publications = publications + 1
        elseif call.operation == "cancel_depart" then cancellations = cancellations + 1 end
    end
    assert(#allocations == 2 and allocations[2].skipCurrent and allocations[2].reservationToken == nil)
    assert(allocations[2].failedJobId == "next")
    assert(departures == 1 and publications == 1 and cancellations == 1)
end)

test("an unconfirmed departure cancellation preserves the existing handoff", function()
    local calls, hops = scenario({target = true,
        rpc = function(operation)
            if operation == "cancel_depart" then return {ok = false, error = "network_error"} end
        end,
        teleport = function(destination, data, attempt, ctx)
            assert(destination == "next" and data.reservationToken == "prepared-lease")
            if attempt == 1 then return false, {reason = "teleport_rejected", retryDelay = 0.1} end
            ctx.active = false
            return true
        end,
    })
    assert(#hops == 2 and #calls == 4 and calls[4].operation == "cancel_depart")
end)

test("departure cancellation keeps recovering after its destination expires", function()
    local calls, hops = scenario({target = true,
        rpc = function(operation, _, count)
            if operation == "allocate" and count == 1 then
                return {ok = true, jobId = "next", token = "prepared-lease", reservationToken = "current-lease", expiresAt = 1006}
            elseif operation == "cancel_depart" then
                return count < 3 and {ok = false, error = "network_error"} or {ok = true}
            end
        end,
        teleport = function(destination, data, attempt, ctx)
            assert(destination == "next" and data.reservationToken == "prepared-lease")
            if attempt == 1 then return false, {reason = "teleport_rejected", retryDelay = 1.2} end
            ctx.active = false
            return true
        end,
    })
    local allocations, cancellations = 0, 0
    for _, call in ipairs(calls) do
        if call.operation == "allocate" then allocations = allocations + 1
        elseif call.operation == "cancel_depart" then cancellations = cancellations + 1 end
    end
    assert(allocations == 2 and cancellations == 3 and #hops == 2)
end)

test("a returned previous server is explicitly retired instead of appearing as an empty pool", function()
    local calls, hops = scenario({resume = {previousJobId = "previous"}, rpc = function(operation, args, count, _, ctx)
        if operation == "allocate" and count == 1 then
            return {ok = true, jobId = "previous", token = "old-lease", reservationToken = "current-lease", expiresAt = 1120}
        elseif operation == "allocate" and count == 2 then
            assert(args.failedJobId == "previous" and args.previousJobId == "previous")
            assert(ctx.state == "RECOVERING" and ctx.detail:find("repeated server", 1, true))
        end
    end})
    assert(#calls == 2 and #hops == 1 and hops[1].destination == "next")
end)

test("unexpected arrival acquires its actual server without borrowing another destination's token", function()
    local calls,hops=scenario({target=true,resume={expectedJobId='old-destination',reservationToken='old-token',previousJobId='previous'},
        rpc=function(operation,args)
            if operation=='allocate'then
                assert(args.jobId=='current' and not args.skipCurrent and args.reservationToken==nil)
            end
        end,
    })
    assert(#hops==1 and calls[2].operation=='publish')
    assert(calls[2].args.jobId=='current' and calls[2].args.reservationToken=='current-lease')
end)

test("a live find with an open slot is claimable without waiting for the searcher's teleport", function()
    local calls=scenario({target=true})
    assert(calls[2].operation=='publish' and calls[2].args.hold==true)
    local full=scenario({target=true,population=6})
    assert(full[2].operation=='publish' and full[2].args.hold==false)
end)

test("a conflicting actual server still skips publication and safely leaves",function()
    local calls,hops=scenario({target=true,resume={expectedJobId='old-destination',reservationToken='old-token'},
        rpc=function(operation,args,count)
            if operation=='allocate'and count==1 then
                assert(not args.skipCurrent and args.reservationToken==nil)
                return {ok=false,error='reservation_lost'}
            elseif operation=='allocate'and count==2 then
                assert(args.skipCurrent and args.reservationToken==nil)
                return {ok=true,jobId='next',token='prepared-lease',expiresAt=1120,currentAccepted=false}
            end
        end,
    })
    assert(#hops==1)
    for _,call in ipairs(calls)do assert(call.operation~='publish')end
end)

print("Passed " .. count .. " searcher behavior tests")
