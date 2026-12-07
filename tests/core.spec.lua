-- Run with: lua tests/core.spec.lua
-- Deterministic executor mocks exercise transport retry, timeout and cancellation.
local function fixture(handler)
    local clock, tasks, serial, jsonSerial = 0, {}, 0, 0
    local registry, files, calls, warnings = {}, {}, {}, {}
    local function signal()
        local callbacks = {}
        return {
            Connect = function(_, fn)
                local entry = {fn = fn, active = true}; table.insert(callbacks, entry)
                return {Disconnect = function() entry.active = false end}
            end,
            fire = function(_, ...) for _, item in ipairs(callbacks) do if item.active then item.fn(...) end end end,
        }
    end
    local function encode(_, value)
        jsonSerial = jsonSerial + 1; local id = "json" .. jsonSerial
        registry[id] = value; return id
    end
    local http = {
        JSONEncode = encode,
        JSONDecode = function(_, value) assert(registry[value], "bad JSON"); return registry[value] end,
        GenerateGUID = function() serial = serial + 1; return "id-" .. serial end,
    }
    local humanoid = {Health = 100}
    local character = {Parent = true, FindFirstChildOfClass = function(_, name) return name == "Humanoid" and humanoid or nil end,
        FindFirstChild = function(_, name) return name == "HumanoidRootPart" and {} or nil end}
    local playerGui = {FindFirstChild = function(_, name) return name == "ScreenGui" and {} or nil end}
    local player = {UserId = 123, Character = character, OnTeleport = signal(), GetJoinData = function() return {} end,
        FindFirstChildOfClass = function(_, name) return name == "PlayerGui" and playerGui or nil end}
    local teleportService = {TeleportInitFailed = signal()}
    local services = {HttpService = http, Players = {LocalPlayer = player}, TeleportService = teleportService,
        CoreGui = {FindFirstChild = function()return nil end},
        GuiService = {ErrorMessageChanged = signal(), GetErrorMessage = function() return "" end}}
    local config = {url = "https://example.supabase.co", key = "sb_publishable_demo", token = string.rep("private", 8)}
    local env = {VICHOP_CONFIG = config}
    local task = {}
    function task.spawn(fn, ...)
        local co = coroutine.create(fn)
        table.insert(tasks, {co = co, wake = clock, args = {...}})
        return co
    end
    function task.wait(delay) return coroutine.yield(delay or 0) end
    local sandbox = setmetatable({
        game = {PlaceId = 1537690962, JobId = "server-a", IsLoaded = function() return true end,
            GetService = function(_, name) return services[name] or {} end},
        os = {clock = function() return clock end, time = function() return 1000 + math.floor(clock) end},
        math = setmetatable({clamp = function(n, low, high) return math.min(high, math.max(low, n)) end}, {__index = math}),
        task = task, getgenv = function() return env end,
        request = function(options) table.insert(calls, options); return handler(options, http, task, #calls, services) end,
        readfile = function(path) assert(files[path], "missing"); return files[path] end,
        writefile = function(path, value) files[path] = value end,
        warn = function(value) table.insert(warnings, value) end,
        Enum = {TeleportState = {InProgress = "InProgress", Failed = "Failed"}},
    }, {__index = _G})
    local core = assert(loadfile("src/shared/core.lua", "t", sandbox))()
    local function run(callback, maxTime)
        task.spawn(callback)
        local steps = 0
        while #tasks > 0 do
            table.sort(tasks, function(a, b) return a.wake < b.wake end)
            local current = table.remove(tasks, 1)
            clock = current.wake
            assert(clock <= (maxTime or 100), "test exceeded simulated deadline")
            local ok, delay = coroutine.resume(current.co, table.unpack(current.args or {}))
            assert(ok, delay)
            if coroutine.status(current.co) ~= "dead" then
                current.wake, current.args = clock + (delay or 0), nil; table.insert(tasks, current)
            end
            steps = steps + 1; assert(steps < 10000, "scheduler stalled")
        end
    end
    return {core = core, env = env, run = run, calls = calls, http = http, files = files,
        warnings = warnings, sandbox = sandbox, task = task, services = services,
        now = function() return clock end}
end

local count = 0
local function test(name, fn)
    fn(); count = count + 1; print("ok " .. count .. " - " .. name)
end

test("RPC retries preserve one idempotency id and never send privileged auth", function()
    local ids = {}
    local f = fixture(function(options, http, _, attempt)
        local body = http:JSONDecode(options.Body)
        ids[attempt] = body.p_args.requestId
        assert(body.p_token == string.rep("private", 8))
        assert(options.Headers.apikey == "sb_publishable_demo")
        assert(options.Headers.Authorization == nil)
        if attempt == 1 then return {StatusCode = 503, Body = "unavailable"} end
        return {StatusCode = 200, Body = http:JSONEncode({ok = true, now = 1020, activeSearchers = 10})}
    end)
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        local response = assert(ctx:rpc("allocate", {jobId = "a"}))
        assert(response.ok and ctx.activeSearchers == 10)
        assert(ids[1] == ids[2] and #f.calls == 2)
        assert(ctx.metrics.retries == 1 and ctx:now() == 1020)
    end)
end)

test("semantic refusal is returned without blindly retrying mutation", function()
    local f = fixture(function(_, http) return {StatusCode = 200, Body = http:JSONEncode({ok = false, error = "claim_lost", now = 1000})} end)
    f.run(function()
        local ctx = assert(f.core.new("killer"))
        local response, err = ctx:rpc("renew", {})
        assert(response.ok == false and err == "claim_lost" and #f.calls == 1)
    end)
end)

test("executor timeout is bounded even when native transport ignores timeout", function()
    local f = fixture(function(_, http, task)
        task.wait(8)
        return {StatusCode = 200, Body = http:JSONEncode({ok = true, now = 1000})}
    end)
    f.env.VICHOP_CONFIG.httpTimeoutSeconds = 2
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        local response, err = ctx:rpc("allocate", {}, 1)
        assert(response == nil and err == "request_timeout")
        assert(f.now() < 2.1 and ctx.metrics.timeouts == 1)
        ctx:stop("test")
    end)
end)

test("replacement runtime fences late responses and disconnects old handlers", function()
    local f = fixture(function(_, http, task)
        task.wait(1)
        return {StatusCode = 200, Body = http:JSONEncode({ok = true, now = 2000})}
    end)
    f.run(function()
        local old = assert(f.core.new("searcher"))
        local stopped = false; old:addCleanup(function() stopped = true end)
        f.task.spawn(function()
            local response, err = old:rpc("allocate", {}, 1)
            assert(response == nil and err == "cancelled")
            assert(old.clockOffset == 0)
        end)
        f.task.wait(0.1)
        old:stop("source_update")
        local replacement = assert(f.core.new("searcher"))
        assert(not old:alive() and replacement:alive() and stopped)
        assert(f.env.__VICHOP_SEARCHER_V2 == replacement)
        replacement:stop("test")
    end)
end)

test("teleport continuation uses cached v2 source and saves lease resume", function()
    local queued
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.queueOnTeleport = true
    f.sandbox.queue_on_teleport = function(source) queued = source end
    f.services.TeleportService.TeleportToPlaceInstance = function(_, _, destination, _, _, data)
        assert(destination == "server-b" and data.reservationToken == "lease")
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        assert(ctx:teleport("server-b", {reservationToken = "lease"}))
        assert(ctx.teleporting == true)
        assert(queued:find("vichop_searcher_v2.lua", 1, true))
        assert(not queued:find("github", 1, true) and not queued:find(f.env.VICHOP_CONFIG.token, 1, true))
        local resume = f.http:JSONDecode(f.files[ctx.resumePath])
        assert(resume.expectedJobId == "server-b" and resume.previousJobId == "server-a")
    end)
end)

test("late teleport failure clears progress latch and applies Flooded backoff", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.services.TeleportService.TeleportToPlaceInstance = function()
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        assert(ctx:teleport("server-b", {}))
        assert(ctx.teleporting and ctx.connections["teleport:error"])
        f.task.wait(0.2)
        f.services.Players.LocalPlayer.OnTeleport:fire("Failed")
        f.services.TeleportService.TeleportInitFailed:fire(f.services.Players.LocalPlayer, {Name = "Flooded"}, "", 1537690962,
            {ServerInstanceId = "server-b"})
        assert(not ctx.teleporting and ctx.teleportFailure.result == "Flooded")
        assert(ctx.teleportFailure.retryDelay == 15)
        local accepted, failure = ctx:teleport("server-b", {})
        assert(not accepted and failure.reason == "retry_backoff" and failure.retryDelay >= 14.9)
    end)
end)

test("healthy same-server startup is deduplicated and retries queue continuation once", function()
    local queueCount, attempts = 0, 0
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.queueOnTeleport = true
    f.sandbox.queue_on_teleport = function() queueCount = queueCount + 1 end
    f.services.TeleportService.TeleportToPlaceInstance = function()
        attempts = attempts + 1
        if attempts == 1 then
            f.services.TeleportService.TeleportInitFailed:fire(f.services.Players.LocalPlayer, {Name = "Failure"}, "", 1537690962,
                {ServerInstanceId = "server-b"})
        else f.services.Players.LocalPlayer.OnTeleport:fire("InProgress") end
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        local duplicate, err = f.core.new("searcher")
        assert(duplicate == nil and err == "already_running" and ctx:alive())
        ctx:wait(4.05)
        assert(not ctx:teleport("server-b", {}))
        ctx:wait(1.05)
        assert(ctx:teleport("server-b", {}))
        assert(queueCount == 1 and attempts == 2)
    end)
end)

test("an updated build replaces a healthy runtime and preserves duplicate protection", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.buildId = "build-one"
    local old = assert(f.core.new("searcher"))
    local cleaned = false
    old:addCleanup(function() cleaned = true end)
    f.env.VICHOP_CONFIG.buildId = "build-two"
    local updated = assert(f.core.new("searcher"))
    assert(cleaned and not old:alive() and old.stopReason == "replaced")
    assert(updated:alive() and updated.buildId == "build-two")
    local duplicate, reason = f.core.new("searcher")
    assert(not duplicate and reason == "already_running" and updated:alive())
end)

test("switching roles stops the old controller and runs its cleanup", function()
    local f = fixture(function() error("no HTTP expected") end)
    local searcher = assert(f.core.new("searcher"))
    local cleaned = false
    searcher:addCleanup(function() cleaned = true end)
    f.env.VICHOP_CONFIG.role = "killer"
    local killer = assert(f.core.new("killer"))
    assert(cleaned and not searcher:alive() and searcher.stopReason == "role_changed")
    assert(killer:alive() and f.env.__VICHOP_KILLER_RUNTIME == killer)
end)

test("stalled InProgress teleport clears the latch and permits recovery", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.teleportProgressTimeoutSeconds = 20
    f.services.TeleportService.TeleportToPlaceInstance = function()
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        assert(ctx:teleport("server-b", {}) and ctx.teleporting)
        ctx:wait(19.9)
        assert(ctx.teleporting and not ctx.teleportFailure)
        ctx:wait(0.3)
        assert(not ctx.teleporting and ctx.teleportFailure.reason == "teleport_stalled")
        assert(ctx.tasks["teleport:watchdog"] == nil)
        local accepted, failure = ctx:teleport("server-b", {})
        assert(not accepted and failure.reason == "retry_backoff")
        ctx:wait(1.1)
        assert(ctx:teleport("server-b", {}))
        ctx:stop("test")
    end)
end)

test("the previous attempt watchdog cannot fail a later healthy teleport", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.teleportProgressTimeoutSeconds = 20
    f.services.TeleportService.TeleportToPlaceInstance = function()
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        local started = f.now()
        assert(ctx:teleport("server-b", {}))
        ctx:wait(0.2)
        f.services.TeleportService.TeleportInitFailed:fire(f.services.Players.LocalPlayer, {Name = "Failure"}, "", 1537690962,
            {ServerInstanceId = "server-b"})
        ctx:wait(1.1)
        assert(ctx:teleport("server-c", {}))
        ctx:wait(19)
        assert(f.now() - started > 20 and f.now() - started < 21.3)
        assert(ctx.teleporting and not ctx.teleportFailure, "Old watchdog must not alter a new attempt")
        ctx:stop("test")
    end)
end)

test("leaving the source server cancels its progress watchdog without reporting failure", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.services.TeleportService.TeleportToPlaceInstance = function()
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        assert(ctx:teleport("server-b", {}))
        ctx:wait(0.2)
        f.sandbox.game.JobId = "server-b"
        f.task.wait(46)
        assert(not ctx:alive() and not ctx.teleportFailure)
        assert(ctx.tasks["teleport:watchdog"] == nil and #f.warnings == 0)
    end)
end)

test("queue aliases restart from the staged source when the primary copy is missing", function()
    for _, alias in ipairs({"queueonteleport", "fluxus"}) do
        local queued, loaded
        local f = fixture(function() error("no HTTP expected") end)
        f.env.VICHOP_CONFIG.queueOnTeleport = true
        local queue = function(source) queued = source end
        if alias == "fluxus" then f.sandbox.fluxus = {queue_on_teleport = queue}
        else f.sandbox.queueonteleport = queue end
        f.files["vichop_searcher_v2.lua.tmp"] = "cached-stage"
        f.services.TeleportService.TeleportToPlaceInstance = function()
            f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
        end
        f.run(function()
            local ctx = assert(f.core.new("searcher"))
            ctx:wait(4.05)
            assert(ctx:teleport("server-b", {}) and queued)
            local continuation = assert(load(queued, "continuation", "t", {
                readfile = f.sandbox.readfile, assert = assert, pcall = pcall, type = type,
                loadstring = function(source) return function() loaded = source end end,
            }))
            continuation()
            assert(loaded == "cached-stage")
            ctx:stop("test")
        end)
    end
end)

test("pending outcome survives old local resume and overrides fresh teleport envelope", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.run(function()
        local ctx = assert(f.core.new("killer"))
        f.files[ctx.resumePath] = f.http:JSONEncode({role = "killer", savedAt = 1, sessionId = "old-session",
            claim = {token = "expired"}, expectedJobId = "stale-server",
            pendingOutcome = {eventId = "event", requestId = "outcome", token = "lease", status = "killed"}})
        f.services.Players.LocalPlayer.GetJoinData = function()
            return {TeleportData = {role = "killer", savedAt = 1000, claim = {token = "different"}}}
        end
        local saved = ctx:resume()
        assert(saved.pendingOutcome.eventId == "event" and saved.sessionId == "old-session")
        assert(saved.claim == nil and saved.expectedJobId == nil)
    end)
end)

test("arrival without character fails closed before queuing or calling teleport", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.services.Players.LocalPlayer.Character = nil
    f.services.TeleportService.TeleportToPlaceInstance = function() error("unsafe teleport") end
    f.run(function()
        local ctx = assert(f.core.new("killer"))
        local ready, why = ctx:readyForTeleport()
        assert(not ready and why == "character_loading")
        local accepted, reason = ctx:teleport("server-b", {})
        assert(not accepted and reason.reason == "not_ready" and not ctx.teleporting)
    end)
end)

test("searcher waits for loaded game and a minimum arrival age without character or UI gates", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.minimumHopSeconds = -1 -- Cannot disable the four-second floor.
    f.services.Players.LocalPlayer.Character = nil
    f.services.Players.LocalPlayer.FindFirstChildOfClass = function() return nil end
    f.sandbox.game.IsLoaded = function() return false end
    f.services.TeleportService.TeleportToPlaceInstance = function()
        f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
    end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        local ready, reason = ctx:readyForTeleport()
        assert(not ready and reason == "game_loading")
        local accepted, failure = ctx:teleport("server-b", {})
        assert(not accepted and failure.reason == "not_ready" and failure.detail == "game_loading")
        f.sandbox.game.IsLoaded = function() return true end
        ready, reason = ctx:readyForTeleport()
        assert(not ready and reason == "arrival_settling")
        ctx:wait(3.9)
        assert(not ctx:readyForTeleport())
        ctx:wait(0.2)
        assert(ctx:readyForTeleport())
        assert(ctx:teleport("server-b", {}))
        assert(ctx.teleporting)
        ctx:stop("test")
    end)
end)

test("searcher arrival settling honors a longer configured minimum", function()
    local f = fixture(function() error("no HTTP expected") end)
    f.env.VICHOP_CONFIG.minimumHopSeconds = 6
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.1)
        local ready, reason = ctx:readyForTeleport()
        assert(not ready and reason == "arrival_settling")
        ctx:wait(2)
        assert(ctx:readyForTeleport())
    end)
end)

test("teleport drains existing native HTTP and rejects requests during preparation and transit", function()
    local nativeFinished, nativeTeleports, observedDrain = false, 0, false
    local f = fixture(function(_, http, task)
        task.wait(1.5)
        nativeFinished = true
        return {StatusCode = 200, Body = http:JSONEncode({ok = true})}
    end)
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        f.services.TeleportService.TeleportToPlaceInstance = function()
            assert(nativeFinished and ctx.inflight == 0 and not ctx.teleportPreparing)
            nativeTeleports = nativeTeleports + 1
            f.services.Players.LocalPlayer.OnTeleport:fire("InProgress")
        end
        f.task.spawn(function()
            local response, status = ctx:request({Url = "https://example.test", Method = "GET"})
            assert(response and status == 200)
        end)
        ctx:wait(0.05)
        assert(ctx.inflight == 1)
        f.task.spawn(function()
            ctx:wait(0.2)
            assert(ctx.teleportPreparing and nativeTeleports == 0)
            local response, status, reason = ctx:request({Url = "https://example.test/new", Method = "GET"})
            assert(not response and status == 0 and reason == "teleport_pending" and #f.calls == 1)
            observedDrain = true
        end)
        assert(ctx:teleport("server-b", {}))
        assert(observedDrain and nativeTeleports == 1 and ctx.teleporting)
        local response, status, reason = ctx:request({Url = "https://example.test/transit", Method = "GET"})
        assert(not response and status == 0 and reason == "teleport_pending" and #f.calls == 1)
        ctx:stop("test")
    end)
end)

test("a logically timed out request still blocks native teleport until its callback finishes", function()
    local f = fixture(function(_, http, task)
        task.wait(20)
        return {StatusCode = 200, Body = http:JSONEncode({ok = true})}
    end)
    f.env.VICHOP_CONFIG.httpTimeoutSeconds = 2
    f.services.TeleportService.TeleportToPlaceInstance = function() error("Must not teleport with native HTTP in flight") end
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:wait(4.05)
        local response, status, reason = ctx:request({Url = "https://example.test", Method = "GET"})
        assert(not response and status == 0 and reason == "request_timeout" and ctx.inflight == 1)
        local started = f.now()
        local accepted, failure = ctx:teleport("server-b", {})
        assert(not accepted and failure.reason == "transport_draining" and failure.retryDelay == 1)
        assert(f.now() - started >= 12 and f.now() - started < 12.2)
        assert(ctx.inflight == 1 and not ctx.teleportPreparing and not ctx.teleporting)
        ctx:wait(6.1)
        assert(ctx.inflight == 0)
    end)
end)

test("a missing or failing continuation queue prevents the native teleport", function()
    for _, failing in ipairs({false, true}) do
        local f = fixture(function() error("no HTTP expected") end)
        f.env.VICHOP_CONFIG.queueOnTeleport = true
        if failing then f.sandbox.queue_on_teleport = function() error("queue unavailable") end end
        f.services.TeleportService.TeleportToPlaceInstance = function() error("Must not teleport without continuation") end
        f.run(function()
            local ctx = assert(f.core.new("searcher"))
            ctx:wait(4.05)
            local accepted, failure = ctx:teleport("server-b", {})
            assert(not accepted and failure.reason == "continuation_unavailable" and not ctx.teleporting)
        end)
    end
end)

test("administrator secret key is rejected before any request", function()
    local f = fixture(function() error("must never send administrator key") end)
    f.env.VICHOP_CONFIG.key = "sb_secret_private"
    local ctx, reason = f.core.new("searcher")
    assert(not ctx and reason == "privileged_key_rejected" and #f.calls == 0)
end)

test("missing private token fails closed before creating runtime or sending requests", function()
    local f = fixture(function() error("should not request") end)
    f.env.VICHOP_CONFIG.token = ""
    local ctx, reason = f.core.new("searcher")
    assert(ctx == nil and reason == "configuration_required" and #f.calls == 0)
end)

test("task failures retain redacted diagnostics and display ERROR", function()
    local f = fixture(function() error("no request expected") end)
    f.run(function()
        local ctx = assert(f.core.new("searcher"))
        ctx:spawn("broken", function() error("test.lua:99 " .. ctx.config.token .. " " .. ctx.config.key) end)
        f.task.wait(0.1)
        assert(ctx.state == "ERROR" and ctx.errorCount == 1)
        assert(ctx.lastError:find("test.lua:99", 1, true))
        assert(not ctx.lastError:find(ctx.config.token, 1, true) and not ctx.lastError:find(ctx.config.key, 1, true))
        assert(ctx.lastError:find("[redacted]", 1, true))
    end)
end)

test("killer cannot hop again during early arrival even with replicated character and UI",function()
    local f=fixture(function()error("no request expected")end)
    f.run(function()
        local ctx=assert(f.core.new("killer"))
        local ready,reason=ctx:readyForTeleport()
        assert(not ready and reason=="arrival_settling")
        ctx:wait(8.05)
        assert(ctx:readyForTeleport())
        ctx:stop("test")
    end)
end)

test("disconnect already visible at startup recovers once across repeated notifications",function()
    local f=fixture(function()error("no request expected")end)
    f.services.GuiService.GetErrorMessage=function()return 'Connection lost' end
    local attempts=0
    f.run(function()
        local ctx=assert(f.core.new('searcher'))
        ctx:watchDisconnect(function(token)
            attempts=attempts+1
            ctx:wait(3)
            assert(token.alive())
        end)
        ctx:wait(.2)
        f.services.GuiService.ErrorMessageChanged:fire()
        ctx:wait(1.5)
        assert(attempts==1)
        ctx:stop('test')
    end)
end)

test("localized native prompt recovers a stalled teleport without loaded game or character",function()
    local f=fixture(function()error('no request expected')end)
    local prompt={Visible=true,Text='Không thể kết nối với trải nghiệm (Mã Lỗi: 2)'}
    local overlay={Visible=true,FindFirstChild=function(_,name)return name=='ErrorPrompt' and prompt end}
    local prompts={Enabled=true,FindFirstChild=function(_,name)return name=='promptOverlay' and overlay end}
    f.services.CoreGui.FindFirstChild=function(_,name)return name=='RobloxPromptGui' and prompts end
    f.sandbox.game.IsLoaded=function()return false end
    f.services.Players.LocalPlayer.Character=nil
    local teleports,queued=0,0
    f.env.VICHOP_CONFIG.queueOnTeleport=true
    f.sandbox.queue_on_teleport=function()queued=queued+1 end
    f.services.TeleportService.TeleportToPlaceInstance=function(_,place,destination,_,_,data)
        assert(place==1537690962 and destination=='server-a')
        assert(data.rejoin and data.claim.eventId=='event' and data.pendingOutcome.requestId=='outcome')
        teleports=teleports+1
        f.services.Players.LocalPlayer.OnTeleport:fire('InProgress')
    end
    f.run(function()
        local ctx=assert(f.core.new('killer'))
        ctx.teleporting=true
        ctx:watchDisconnect(function()
            assert(ctx:teleport('server-a',{rejoin=true,claim={eventId='event'},pendingOutcome={requestId='outcome'}}))
            ctx:stop('test')
        end)
        ctx:wait(.2)
        assert(teleports==1 and queued==1)
        local resume=f.http:JSONDecode(f.files[ctx.resumePath])
        assert(resume.pendingOutcome.requestId=='outcome' and resume.claim.eventId=='event')
    end)
end)

test("hidden prompts and disabled auto rejoin do not start recovery",function()
    local f=fixture(function()error('no request expected')end)
    local prompt={Visible=false}
    local overlay={Visible=true,FindFirstChild=function()return prompt end}
    f.services.CoreGui.FindFirstChild=function()return {Enabled=true,FindFirstChild=function()return overlay end}end
    local attempts=0
    f.run(function()
        local ctx=assert(f.core.new('searcher'))
        ctx:watchDisconnect(function()attempts=attempts+1;ctx:stop('test')end)
        ctx:wait(1.1);assert(attempts==0)
        ctx.config.autoRejoin=false;prompt.Visible=true
        f.services.GuiService.ErrorMessageChanged:fire()
        ctx:wait(1.1);assert(attempts==0)
        ctx.config.autoRejoin=true
        ctx:wait(1.1);assert(attempts==1)
    end)
end)

print("Passed " .. count .. " core behavior tests")
