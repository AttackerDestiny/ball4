-- Executor-facing runtime. No configuration or credential is baked into the bundle.
local Core = {}

local function copy(source)
    local target = {}
    for key, value in pairs(type(source) == "table" and source or {}) do
        target[key] = value
    end
    return target
end

local function readJson(httpService, path)
    if type(readfile) ~= "function" then return nil end
    local ok, raw = pcall(readfile, path)
    if not ok or type(raw) ~= "string" then return nil end
    local decodedOk, value = pcall(httpService.JSONDecode, httpService, raw)
    return decodedOk and type(value) == "table" and value or nil
end

function Core.new(role)
    if game.PlaceId ~= 1537690962 then return nil, "wrong_place" end
    local env = type(getgenv) == "function" and getgenv() or _G
    local services = {}
    for _, name in ipairs({"HttpService", "Players", "TeleportService", "ReplicatedStorage", "CoreGui", "GuiService", "TweenService", "RunService", "UserInputService", "StarterGui"}) do
        services[name] = game:GetService(name)
    end
    local deadline = os.clock() + 30
    while not services.Players.LocalPlayer and os.clock() < deadline do task.wait(0.1) end
    local player = services.Players.LocalPlayer
    if not player then return nil, "player_unavailable" end
    local configPath = (role == "app" and "vichop_app_" or "vichop_config_") .. tostring(player.UserId) .. ".json"
    local config = readJson(services.HttpService, configPath) or readJson(services.HttpService, configPath .. ".tmp") or {}
    for key, value in pairs(type(env.VICHOP_CONFIG) == "table" and env.VICHOP_CONFIG or {}) do config[key] = value end
    config.url = type(config.url) == "string" and config.url:gsub("/+$", "") or ""
    if not config.url:match("^https://[^/%s]+$") or type(config.key) ~= "string" or config.key == ""
        or type(config.token) ~= "string" or #config.token < 32 then
        warn("[Vichop] Set VICHOP_CONFIG url, key and private device token before starting")
        return nil, "configuration_required"
    end
    if role ~= "app" and config.role and config.role ~= role then return nil, "different_role" end
    if config.key:match("^sb_secret_") then
        warn("[Vichop] Use the project publishable key, never an administrator secret key")
        return nil, "privileged_key_rejected"
    end
    local httpRequest = request or http_request or (syn and syn.request)
    if type(httpRequest) ~= "function" then
        warn("[Vichop] Executor HTTPS requests are unavailable")
        return nil, "http_unavailable"
    end
    local runtimeKey = "__VICHOP_" .. string.upper(role) .. "_RUNTIME"
    local previous = env[runtimeKey]
    if type(previous) == "table" then
        if previous.role == role and previous.jobId == game.JobId and previous.active and previous.buildId == config.buildId
            and previous.state ~= "ERROR" and type(previous.alive) == "function" and previous:alive() then
            return nil, "already_running"
        end
        local shutdown = previous.stop or previous.shutdown
        if type(shutdown) == "function" then pcall(shutdown, previous, "replaced") end
        previous.active = false
    end
    local other = role ~= "app" and env["__VICHOP_" .. (role == "searcher" and "KILLER" or "SEARCHER") .. "_RUNTIME"]
    if type(other) == "table" and other.active then
        local shutdown = other.stop or other.shutdown
        if type(shutdown) == "function" then pcall(shutdown, other, "role_changed") end
        other.active = false
    end
    local ctx = {
        services = services, env = env, config = config, player = player,
        role = role, jobId = game.JobId, active = true, tasks = {}, connections = {},
        cleanups = {}, clockOffset = 0, state = "STARTING", detail = "Connecting",
        metrics = {requests = 0, downloadedBytes = 0, retries = 0, timeouts = 0},
        inflight = 0, generation = services.HttpService:GenerateGUID(false), buildId = config.buildId,
        startedAt = os.clock(),
        resumePath = "vichop_" .. role .. "_resume_" .. tostring(player.UserId) .. ".json",
    }
    local continuation=env.__VICHOP_CONTINUATION
    if config.entryFile=='vichop.lua'and continuation and continuation.jobId==game.JobId and continuation.queued then
        ctx.queueInstalled=true
    end
    env[runtimeKey] = ctx
    local app = env.__VICHOP_APPLICATION
    if role ~= "app" and app and app.ctx then
        app.runtime = ctx; app.ctx.config = ctx.config
    end
    env["__VICHOP_" .. string.upper(role) .. "_V2"] = ctx

    function ctx:alive()
        return self.active and env[runtimeKey] == self and game.JobId == self.jobId
    end
    function ctx:id() return services.HttpService:GenerateGUID(false) end
    function ctx:now() return os.time() + self.clockOffset end
    function ctx:setStatus(state, detail)
        self.state, self.detail = state, detail or ""
        if self.onStatus then pcall(self.onStatus, state, self.detail) end
    end
    function ctx:checkpoint(stage, values)
        local record={stage=stage,role=role,jobId=self.jobId,at=os.time(),uptime=os.clock()-self.startedAt}
        for key,value in pairs(values or {})do
            if type(value)=='number'or type(value)=='boolean'then record[key]=value end
        end
        self.lastCheckpoint=record
        self:writeJson("vichop_checkpoint_"..tostring(player.UserId)..".json",record)
    end
    function ctx:reportError(name, errorValue)
        local detail = tostring(errorValue)
        -- Retain a useful source/line diagnostic locally, with configured secrets removed.
        for key, value in pairs(config) do
            if type(value) == "string" and value ~= "" and (key == "token" or key == "key"
                or tostring(key):lower():find("webhook", 1, true) or tostring(key):lower():find("password", 1, true)) then
                detail = detail:gsub(value:gsub("(%W)", "%%%1"), "[redacted]")
            end
        end
        self.lastError = name .. ": " .. detail:sub(1, 1000)
        self.errorCount = (self.errorCount or 0) + 1
        self:setStatus("ERROR", "Task stopped: " .. name)
        warn("[Vichop/" .. role .. "] Task failed: " .. name)
    end
    function ctx:wait(seconds)
        local untilClock = os.clock() + math.max(0, seconds or 0)
        repeat
            if not self:alive() then return false end
            task.wait(math.min(0.1, math.max(0, untilClock - os.clock())))
        until os.clock() >= untilClock
        return self:alive()
    end
    function ctx:disconnect(name)
        local connection = self.connections[name]
        self.connections[name] = nil
        if connection then pcall(function() connection:Disconnect() end) end
    end
    function ctx:connect(name, signal, callback)
        self:disconnect(name)
        local connection = signal:Connect(function(...)
            if self:alive() then callback(...) end
        end)
        self.connections[name] = connection
        return connection
    end
    function ctx:cancel(name)
        local token = self.tasks[name]
        if token then token.active = false end
        self.tasks[name] = nil
    end
    function ctx:taskAlive(token)
        return self:alive() and token.active and self.tasks[token.name] == token
    end
    function ctx:spawn(name, callback)
        self:cancel(name)
        local token = {name = name, active = true}
        token.alive = function() return self:taskAlive(token) end
        self.tasks[name] = token
        task.spawn(function()
            if not token.alive() then return end
            local ok, err = pcall(callback, token)
            if self.tasks[name] == token then self.tasks[name] = nil end
            token.active = false
            if not ok and self:alive() then
                self:reportError(name, err)
            end
        end)
        return token
    end
    function ctx:addCleanup(callback) table.insert(self.cleanups, callback) end
    function ctx:stop(reason)
        if not self.active then return end
        self.active = false
        self.stopReason = reason or "stopped"
        for _, token in pairs(self.tasks) do token.active = false end
        for name in pairs(self.connections) do self:disconnect(name) end
        for _, callback in ipairs(self.cleanups) do pcall(callback) end
        self.tasks, self.cleanups = {}, {}
    end
    ctx.shutdown = function(reason) ctx:stop(reason) end
    function ctx:readJson(path) return readJson(services.HttpService, path) end
    function ctx:saveConfig()
        local ok=self:writeJson(configPath,self.config)
        if ok and self.onConfigSaved then pcall(self.onConfigSaved)end
        return ok
    end
    function ctx:writeJson(path, value)
        if type(writefile) ~= "function" then return false end
        local encodedOk, encoded = pcall(services.HttpService.JSONEncode, services.HttpService, value)
        if not encodedOk then return false end
        -- The temporary copy gives recovery a complete JSON value after interrupted writes.
        local staged = pcall(writefile, path .. ".tmp", encoded)
        if not staged then return false end
        return pcall(writefile, path, encoded)
    end
    function ctx:resume()
        local ok, join = pcall(player.GetJoinData, player)
        local data = ok and type(join) == "table" and join.TeleportData or nil
        local saved, staged = self:readJson(self.resumePath), self:readJson(self.resumePath .. ".tmp")
        if staged and (not saved or (tonumber(staged.savedAt) or 0) >= (tonumber(saved.savedAt) or 0)) then saved = staged end
        local function fresh(value)
            return type(value) == "table" and value.role == role and tonumber(value.savedAt)
                and os.time() - value.savedAt >= 0 and os.time() - value.savedAt <= 180
        end
        -- Outcome delivery is an outbox, not a short-lived teleport lease. Keep
        -- it through long outages, without restoring stale claim authority.
        if role == "killer" and saved and saved.role == role and type(saved.pendingOutcome) == "table" then
            if fresh(saved) then return saved end
            return {role = role, pendingOutcome = saved.pendingOutcome, sessionId = saved.sessionId, savedAt = saved.savedAt}
        end
        if fresh(data) then return data end
        if fresh(saved) then return saved end
        return {}
    end
    function ctx:saveResume(data)
        local value = copy(data)
        value.role, value.savedAt = role, os.time()
        return self:writeJson(self.resumePath, value)
    end
    function ctx:request(options)
        if not self:alive() then return nil, 0, "cancelled" end
        if self.teleportPreparing or self.teleporting then return nil, 0, "teleport_pending" end
        -- A few executors ignore Timeout; a wall clock deadline also fences late responses.
        if self.inflight >= 3 then return nil, 0, "transport_busy" end
        local timeout = math.clamp(tonumber(options.Timeout or config.httpTimeoutSeconds) or 10, 2, 20)
        options.Timeout = timeout
        self.inflight = self.inflight + 1
        self.metrics.requests = self.metrics.requests + 1
        local completed, response, requestOk = false, nil, false
        task.spawn(function()
            requestOk, response = pcall(httpRequest, options)
            self.inflight = math.max(0, self.inflight - 1)
            completed = true
        end)
        local untilClock = os.clock() + timeout
        while not completed and self:alive() and os.clock() < untilClock do task.wait(0.025) end
        if not self:alive() then return nil, 0, "cancelled" end
        if not completed then
            self.metrics.timeouts = self.metrics.timeouts + 1
            return nil, 0, "request_timeout"
        end
        if not requestOk or type(response) ~= "table" then return nil, 0, "network_error" end
        local body = response.Body or response.body or ""
        self.metrics.downloadedBytes = self.metrics.downloadedBytes + (type(body) == "string" and #body or 0)
        local status = tonumber(response.StatusCode or response.status_code or response.Status) or 0
        return response, status
    end
    function ctx:rpc(operation, arguments, attempts)
        local args = copy(arguments)
        args.requestId = args.requestId or self:id()
        local encodedOk, body = pcall(services.HttpService.JSONEncode, services.HttpService,
            {p_token = config.token, p_op = operation, p_args = args})
        if not encodedOk then return nil, "encoding_error" end
        local lastError = "network_error"
        for attempt = 1, math.clamp(tonumber(attempts) or 3, 1, 4) do
            local response, status, transportError = self:request({
                Url = config.url .. "/rest/v1/rpc/vichop_rpc", Method = "POST",
                Headers = {["Content-Type"] = "application/json", apikey = config.key}, Body = body,
            })
            if not self:alive() then return nil, "cancelled" end
            if status >= 200 and status < 300 then
                local ok, data = pcall(services.HttpService.JSONDecode, services.HttpService, response.Body or response.body or "")
                if ok and type(data) == "table" and type(data.ok) == "boolean" then
                    if type(data.now) == "number" then self.clockOffset = data.now - os.time() end
                    if type(data.activeSearchers) == "number" then self.activeSearchers = data.activeSearchers end
                    return data, data.ok and nil or data.error
                end
                lastError = "invalid_response"
            else
                lastError = transportError or ("http_" .. tostring(status))
                if status ~= 0 and status ~= 408 and status ~= 429 and status < 500 then return nil, lastError end
            end
            if attempt < (tonumber(attempts) or 3) then
                self.metrics.retries = self.metrics.retries + 1
                local delay = math.min(4, 0.4 * 2 ^ (attempt - 1)) + math.random() * 0.2
                local headers = response and (response.Headers or response.headers) or {}
                for key, value in pairs(type(headers) == "table" and headers or {}) do
                    if string.lower(tostring(key)) == "retry-after" then delay = math.clamp(tonumber(value) or delay, delay, 15) end
                end
                if not self:wait(delay) then return nil, "cancelled" end
            end
        end
        return nil, lastError
    end
    function ctx:roomRPC(arguments)
        local encoded = services.HttpService:JSONEncode({p_token=config.token,p_args=arguments or {}})
        local response,status=self:request({Url=config.url.."/rest/v1/rpc/vichop_room",Method="POST",Headers={["Content-Type"]="application/json",apikey=config.key},Body=encoded})
        if status>=200 and status<300 then
            local ok,value=pcall(services.HttpService.JSONDecode,services.HttpService,response.Body or response.body or "")
            if ok and type(value)=="table"then return value end
        end
        return nil
    end
    function ctx:watchDisconnect(callback)
        local gui = services.GuiService
        local function check()
            if config.autoRejoin == false or self.tasks["connection:recover"] then return end
            local ok, message = pcall(gui.GetErrorMessage, gui)
            local disconnected = ok and type(message) == "string" and message ~= ""
            -- The native connection prompt may appear without ErrorMessageChanged,
            -- including localized Error 2 dialogs during a failed transition.
            local coreGui = services.CoreGui
            local prompts = coreGui and coreGui:FindFirstChild("RobloxPromptGui")
            local overlay = prompts and prompts:FindFirstChild("promptOverlay")
            local prompt = overlay and overlay:FindFirstChild("ErrorPrompt")
            if prompt and prompt.Visible and overlay.Visible and prompts.Enabled then disconnected = true end
            if not disconnected then return end
            self.teleporting = false
            self:cancel("teleport:watchdog")
            self:spawn("connection:recover", callback)
        end
        self:connect("connection:error", gui.ErrorMessageChanged, check)
        self:spawn("connection:watch", function(token)
            while token.alive() do
                check()
                self:wait(1)
            end
        end)
    end
    function ctx:readyForTeleport()
        -- Prefetch and scan early, but avoid tearing down an initializing client.
        -- Character and interface replication still do not gate a searcher.
        if role == "searcher" then
            if not game:IsLoaded() then return false, "game_loading" end
            local minimum = math.clamp(tonumber(config.minimumHopSeconds) or 4, 4, 30)
            if os.clock() - self.startedAt < minimum then return false, "arrival_settling" end
            return player ~= nil and game.PlaceId == 1537690962 and type(game.JobId) == "string" and game.JobId ~= ""
        end
        if not game:IsLoaded() then return false, "game_loading" end
        local character = player.Character
        if not character or not character.Parent then return false, "character_loading" end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if not humanoid or humanoid.Health <= 0 or not character:FindFirstChild("HumanoidRootPart") then
            return false, "character_loading"
        end
        local playerGui = player:FindFirstChildOfClass("PlayerGui")
        if not playerGui or not playerGui:FindFirstChild("ScreenGui") then return false, "interface_loading" end
        local minimum=math.clamp(tonumber(config.minimumHopSeconds)or 8,8,30)
        if os.clock()-self.startedAt<minimum then return false,"arrival_settling"end
        return true
    end
    function ctx:teleport(destination, data)
        if not self:alive() or self.teleporting or self.teleportPreparing then return false, "teleport_busy" end
        if type(destination) ~= "string" or destination == "" then return false, "invalid_destination" end
        if self.teleportRetryAt and os.clock() < self.teleportRetryAt then
            return false, {reason = "retry_backoff", result = self.teleportFailure and self.teleportFailure.result,
                retryDelay = self.teleportRetryAt - os.clock()}
        end
        -- A disconnected or failed-loading character cannot satisfy normal
        -- arrival gates. Recovery still uses the same resume/continuation path.
        local ready, notReadyReason
        if type(data) == "table" and data.rejoin == true then
            ready = player ~= nil and game.PlaceId == 1537690962
        else
            ready, notReadyReason = self:readyForTeleport()
        end
        if not ready then return false, {reason = "not_ready", detail = notReadyReason, retryDelay = 0.25} end
        -- Native executor HTTP callbacks can still be pending after our logical
        -- timeout. Do not destroy their Lua state mid-request during teleport.
        self.teleportPreparing = true
        local drainUntil = os.clock() + 12
        while self.inflight > 0 and self:alive() and os.clock() < drainUntil do self:wait(0.05) end
        self.teleportPreparing = false
        if not self:alive() then return false, {reason = "cancelled", retryDelay = 0} end
        if self.inflight > 0 then
            return false, {reason = "transport_draining", retryDelay = 1}
        end
        self.teleporting = true
        self:cancel("teleport:watchdog")
        self.teleportFailure = nil
        local context = copy(data)
        context.role, context.previousJobId, context.expectedJobId = role, game.JobId, destination
        context.savedAt = os.time()
        self:saveResume(context)
        local progressing, failure = false, nil
        local function fail(reason, result)
            local enumName = result and (result.Name or tostring(result)) or nil
            failure = {reason = reason, result = enumName, retryDelay = enumName == "Flooded" and 15 or 1}
            self.teleportFailure, self.teleporting = failure, false
            self.teleportRetryAt = math.max(self.teleportRetryAt or 0, os.clock() + failure.retryDelay)
            -- Failed may arrive before InitFailed supplies the useful enum.
            if result then self:disconnect("teleport:error") end
            self:disconnect("teleport:state")
        end
        self:connect("teleport:error", services.TeleportService.TeleportInitFailed, function(who, result, _, _, options)
            if who == player then
                local target = options and options.ServerInstanceId
                if not target or target == "" or target == destination then fail("teleport_rejected", result) end
            end
        end)
        self:connect("teleport:state", player.OnTeleport, function(state)
            if state == Enum.TeleportState.InProgress then progressing = true end
            if state == Enum.TeleportState.Failed then fail("teleport_failed") end
        end)
        local queue = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
            or (fluxus and fluxus.queue_on_teleport)
        if config.queueOnTeleport == true and type(queue) == "function" and not self.queueInstalled then
            -- Opt in only when autoexecute does not already load the role.
            local sourceFile = config.entryFile or ("vichop_" .. role .. "_v2.lua")
            self.queueInstalled = pcall(queue, "local p=" .. string.format("%q", sourceFile)
                .. "; local ok,s=pcall(readfile,p); if not ok then ok,s=pcall(readfile,p..'.tmp') end;"
                .. " assert(ok and type(s)=='string','[Vichop] Saved role source unavailable');"
                .. " local f,e=loadstring(s); assert(f,e); f()")
        end
        if config.queueOnTeleport == true and not self.queueInstalled then
            fail("continuation_unavailable")
            return false, failure
        end
        self:checkpoint("teleport_call")
        local ok = pcall(services.TeleportService.TeleportToPlaceInstance, services.TeleportService,
            game.PlaceId, destination, player, nil, context)
        if not ok then fail("teleport_call_failed") end
        local untilClock = os.clock() + math.clamp(tonumber(config.teleportTimeoutSeconds) or 9, 4, 15)
        while self:alive() and not failure and not progressing and os.clock() < untilClock do task.wait(0.05) end
        if not self:alive() then return false, {reason = "cancelled", retryDelay = 0} end
        if progressing and not failure then
            -- InProgress sometimes arrives without a final failure event. Let
            -- the controller recover rather than waiting forever in this server.
            self:spawn("teleport:watchdog", function(token)
                local timeout = math.clamp(tonumber(config.teleportProgressTimeoutSeconds) or 45, 20, 120)
                if self:wait(timeout) and token.alive() and self.teleporting then
                    fail("teleport_stalled")
                end
            end)
            return true
        end
        if not failure then fail("teleport_timeout") end
        return false, failure
    end
    -- Persist device settings only in this account's executor filesystem.
    ctx:writeJson(configPath, config)
    return ctx
end

return Core
