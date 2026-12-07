local ctx, startupError = modules["shared/core"].new("killer")
if not ctx then return startupError end
local watcher = modules["shared/monsters"].new(ctx)
local S, player = ctx.services, ctx.player
ctx.config.killMode = ctx.config.killMode == "walk" and "walk" or "fly"
if type(ctx.config.nectarSaving) ~= "table" then ctx.config.nectarSaving = {} end
local nectarConfig = ctx.config.nectarSaving
nectarConfig.nectar = nectarConfig.nectar or "Comforting"
nectarConfig.planter = nectarConfig.planter or "Paper"
nectarConfig.field = nectarConfig.field or "Dandelion Field"
nectarConfig.harvest = nectarConfig.harvest or "either"
local performance = modules["shared/performance"].new(ctx)
local fields, travel = modules["shared/fields"], modules["shared/travel"]
local walking = modules["shared/walking"].new(ctx, fields, travel)
local nectar = modules["shared/nectar"].new(ctx, fields, travel, modules["shared/hive"])
ctx.walking = walking
local sprouts=modules["shared/sprouts"].new(ctx,fields,travel,walking,modules["shared/hive"])
local solo=modules["shared/solo"] and modules["shared/solo"].new(ctx,watcher,modules["shared/search_settings"])
local resume = ctx:resume()
local stats = ctx:readJson("vichop_stats.json") or ctx:readJson("vichop_stats.json.tmp") or {}
for _, key in ipairs({"totalKills", "totalStingers", "sessionKills", "sessionStingers", "giftedKills", "sessionGiftedKills"}) do
    stats[key] = math.max(0, tonumber(stats[key]) or 0)
end
if os.time() - (tonumber(stats.updatedAt) or 0) > 1200 and not resume.claim and not resume.pendingOutcome then
    stats.sessionKills, stats.sessionStingers, stats.sessionGiftedKills = 0, 0, 0
    stats.startedAt = os.time()
end
stats.startedAt = tonumber(stats.startedAt) or os.time()
stats.sessionStartedAt = stats.startedAt
stats.sessionId = stats.sessionId or ctx:id()
stats.countedEvents = type(stats.countedEvents) == "table" and stats.countedEvents or {}
ctx.stats, ctx.currentClaim, ctx.pendingOutcome = stats, resume.claim, resume.pendingOutcome
local hud = modules["shared/hud"].new(ctx, stats)
modules["shared/options"].new(ctx, hud, modules["shared/nectar"], performance, {
    planters=modules["shared/planter_ui"],factory=modules["vendor/windui"],layout=modules["shared/interface"].layout,pick=modules["shared/interface"].pick,
})
local function saveStats()
    stats.updatedAt = os.time()
    return ctx:writeJson("vichop_stats.json", stats)
end
function ctx:resetSession()
    local ok, message = modules["shared/session"].reset(self, stats)
    if ok then hud:update(self.state, self.detail, stats) end
    return ok, message
end
ctx.onStatus = function(state, detail)
    stats.activeSearchers = ctx.activeSearchers
    hud:update(state, detail, stats)
end
local function checkpoint(extra)
    local value = {claim = ctx.currentClaim, sessionId = stats.sessionId, pendingOutcome = ctx.pendingOutcome}
    for key, item in pairs(extra or {}) do value[key] = item end
    return ctx:saveResume(value)
end
local cache
local function stingers()
    if not cache then
        local module = S.ReplicatedStorage:FindFirstChild("ClientStatCache")
        if module then local ok, result = pcall(require, module); if ok then cache = result end end
    end
    if cache and type(cache.Get) == "function" then
        local ok, result = pcall(cache.Get, cache)
        local amount = ok and type(result) == "table" and result.Eggs and tonumber(result.Eggs.Stinger)
        if amount then return math.max(0, math.floor(amount)) end
    end
    local core = player:FindFirstChild("CoreStats")
    local value = core and core:FindFirstChild("Stingers")
    return value and tonumber(value.Value) or nil
end
local function character()
    local model = player.Character
    local humanoid = model and model:FindFirstChildOfClass("Humanoid")
    local root = model and model:FindFirstChild("HumanoidRootPart")
    if humanoid and root and humanoid.Health > 0 then return model, humanoid, root end
    return nil
end
local movement
local function stopMovement()
    if not movement then return end
    -- Stop the physics-step writer before restoring the original collisions.
    ctx:disconnect("combat:noclip")
    ctx:disconnect("combat:characterPart")
    for _, item in ipairs(movement.objects) do item:Destroy() end
    for part, original in pairs(movement.collisions) do
        if part.Parent then part.CanCollide = original end
    end
    if movement.humanoid.Parent then movement.humanoid.AutoRotate = movement.autoRotate end
    movement = nil
end
ctx:addCleanup(stopMovement)
ctx:addCleanup(function() hud:destroy() end)
local function startMovement()
    local model, humanoid, root = character()
    if not model then return nil end
    if movement and movement.character == model then return movement end
    stopMovement()
    local attachment = Instance.new("Attachment")
    attachment.Name, attachment.Parent = "VichopV2", root
    local position = Instance.new("AlignPosition")
    position.Mode, position.Attachment0 = Enum.PositionAlignmentMode.OneAttachment, attachment
    position.MaxForce, position.MaxVelocity, position.Responsiveness = 1000000, 130, 55
    position.ApplyAtCenterOfMass, position.Position, position.Parent = true, root.Position, root
    local orientation = Instance.new("AlignOrientation")
    orientation.Mode, orientation.Attachment0 = Enum.OrientationAlignmentMode.OneAttachment, attachment
    orientation.MaxTorque, orientation.Responsiveness = 1000000, 40
    orientation.CFrame, orientation.Parent = root.CFrame.Rotation, root
    movement = {character = model, humanoid = humanoid, root = root, position = position,
        orientation = orientation, objects = {position, orientation, attachment},
        autoRotate = humanoid.AutoRotate, collisions = {}}
    local record = movement
    local function noclip(part)
        if not part:IsA("BasePart") then return end
        if record.collisions[part] == nil then record.collisions[part] = part.CanCollide end
        part.CanCollide = false
    end
    for _, part in ipairs(model:QueryDescendants("BasePart")) do noclip(part) end
    ctx:connect("combat:characterPart", model.DescendantAdded, noclip)
    ctx:connect("combat:noclip", S.RunService.PreSimulation, function()
        -- Humanoid physics can turn torso collisions back on after the initial
        -- snapshot. Reapply before every physics step without rescanning.
        for part in pairs(record.collisions) do
            if part.Parent then part.CanCollide = false end
        end
    end)
    humanoid.AutoRotate = false
    return movement
end
local function ownedHive()
    local platforms = workspace:FindFirstChild("HivePlatforms")
    if not platforms then return nil end
    for _, platform in ipairs(platforms:GetChildren()) do
        local ref = platform:FindFirstChild("Hive")
        local hive = ref and ref.Value
        local owner, who = hive and hive:FindFirstChild("Owner"), platform:FindFirstChild("PlayerRef")
        if (owner and owner.Value == player) or (who and who.Value == player) then return hive end
    end
    return nil
end
local function claimHive()
    return modules["shared/hive"].claim(ctx)
end

local hazards = {}
local function observeHazard(part)
    if part:IsA("BasePart") and (part.Name == "Thorn" or part.Name == "WarningDisk") then
        hazards[part] = os.clock()
    end
end
local function safePosition(target, current)
    local points, active = {target}, {}
    for part, appeared in pairs(hazards) do
        if not part.Parent or os.clock() - appeared > 5 then hazards[part] = nil
        elseif #active < 64 then active[#active + 1] = part.Position end
    end
    if #active == 0 then return target + Vector3.new(0, 14, 0) end
    for i = 0, 7 do
        local angle = i * math.pi / 4
        points[#points + 1] = target + Vector3.new(math.cos(angle) * 20, 0, math.sin(angle) * 20)
    end
    local best, bestScore
    for _, point in ipairs(points) do
        local clearance = math.huge
        for _, hazard in ipairs(active) do
            clearance = math.min(clearance, (Vector2.new(point.X, point.Z) - Vector2.new(hazard.X, hazard.Z)).Magnitude)
        end
        local score = math.min(clearance, 16) * 10 - (point - target).Magnitude - (point - current).Magnitude * 0.1
        if not bestScore or score > bestScore then best, bestScore = point, score end
    end
    return (best or target) + Vector3.new(0, 14, 0)
end
local function bindHazards()
    hazards = {}
    local particles = workspace:FindFirstChild("Particles")
    if particles then
        for _, item in ipairs(particles:GetChildren()) do observeHazard(item) end
        ctx:connect("combat:hazards", particles.ChildAdded, observeHazard)
    end
end
local function endFight()
    walking:stop()
    stopMovement()
    for _, name in ipairs({"combat:dead", "combat:health", "combat:hazards"}) do ctx:disconnect(name) end
    hazards = {}
end
ctx:addCleanup(endFight)

local function recordOutcome(outcome)
    local counted = stats.lastKillEventId == outcome.eventId
    for _, id in ipairs(stats.countedEvents) do if id == outcome.eventId then counted = true; break end end
    if outcome.status == "killed" and not counted then
        stats.totalKills, stats.sessionKills = stats.totalKills + 1, stats.sessionKills + 1
        if outcome.gifted then stats.giftedKills=(stats.giftedKills or 0)+1;stats.sessionGiftedKills=(stats.sessionGiftedKills or 0)+1 end
        local gained = math.max(0, tonumber(outcome.stingers) or 0)
        stats.totalStingers, stats.sessionStingers = stats.totalStingers + gained, stats.sessionStingers + gained
        stats.lastKillEventId = outcome.eventId
        table.insert(stats.countedEvents, outcome.eventId)
        if #stats.countedEvents > 64 then table.remove(stats.countedEvents, 1) end
    end
    stats.lastResult = outcome.status == "killed" and (outcome.rewardKnown and ("+" .. outcome.stingers .. " stingers") or "Kill · reward unknown")
        or (outcome.reason or "Failed")
    return saveStats()
end
local function webhook(outcome)
    local url = ctx.config.webhookUrl or ctx.env.VICHOP_WEBHOOK_URL
    if type(url) ~= "string" or not url:match("^https://[^/]*discord[^/]*/api/webhooks/") then return end
    ctx:spawn("webhook", function()
        local fields = {
            {name = "Reward", value = outcome.rewardKnown and ("+" .. tostring(outcome.stingers)) or "Unknown", inline = true},
            {name = "Session kills", value = tostring(stats.sessionKills), inline = true},
            {name = "Session stingers", value = tostring(stats.sessionStingers), inline = true},
            {name = "Total Kill", value = tostring(stats.totalKills), inline = true},
            {name = "Total Stinger", value = tostring(stats.totalStingers), inline = true},
            {name = "Active searchers", value = tostring(ctx.activeSearchers or 0), inline = true},
        }
        local body = S.HttpService:JSONEncode({username = "Vichop Tracker", embeds = {{
            title = outcome.status == "killed" and "Vicious defeated" or "Hunt failed",
            description = outcome.reason or "Confirmed death", color = outcome.status == "killed" and 4251506 or 14695778,
            fields = fields,
        }}})
        -- Outcome counting is durable; webhook delivery is best effort and never blocks hopping.
        ctx:request({Url = url, Method = "POST", Headers = {["Content-Type"] = "application/json"}, Body = body, Timeout = 5})
    end)
end
local function finishOutcome(outcome)
    ctx.pendingOutcome = outcome
    checkpoint()
    ctx:setStatus("SAVING", "Confirming outcome")
    while ctx:alive() do
        local result = ctx:rpc("outcome", outcome)
        if result and result.ok then
            if not recordOutcome(outcome) and type(writefile) == "function" then
                ctx:setStatus("RECOVERING", "Outcome accepted; retrying local statistics save")
                ctx:wait(2)
                continue
            end
            ctx.currentClaim = nil
            ctx.pendingOutcome = nil
            if not checkpoint() and type(writefile) == "function" then
                ctx.pendingOutcome = outcome
                ctx:setStatus("RECOVERING", "Retrying durable outcome acknowledgement")
                ctx:wait(2)
                continue
            end
            webhook(outcome)
            return true
        end
        if result and (result.error == "lease_lost" or result.error == "claim_lost" or result.error == "unauthorized") then
            ctx:setStatus("CLAIM_LOST", "Outcome was not accepted")
            ctx.currentClaim = nil
            ctx.pendingOutcome = nil
            checkpoint()
            return false
        end
        if result then
            -- Keep the pending record for inspection; a semantic refusal cannot
            -- be repaired by sending the same payload forever.
            ctx:setStatus("ERROR", "Outcome rejected: " .. tostring(result.error))
            warn("[Vichop/Killer] Outcome rejected: " .. tostring(result.error))
            ctx:stop("outcome_rejected")
            return false
        end
        ctx:setStatus("RECOVERING", "Outcome saved locally; retrying")
        ctx:wait(2)
    end
    return false
end
local function hunt(claim)
    local arrivalDeadline = os.clock() + 15
    while ctx:alive() and not game:IsLoaded() and os.clock() < arrivalDeadline do ctx:wait(0.1) end
    ctx:checkpoint("hunt_arrived")
    if not claimHive() then
        if ctx:alive() and not ctx.recovering then
            return finishOutcome({requestId = ctx:id(), eventId = claim.eventId, token = claim.token,
                status = "failed", reason = "hive_unavailable", rewardKnown = false})
        end
        return false
    end
    local model, humanoid, level
    local deadline = os.clock() + 12
    repeat
        model, humanoid, level = watcher:get()
        if model then break end
        ctx:setStatus("WAITING_TARGET", "Waiting for target replication")
        ctx:wait(0.1)
    until not ctx:alive() or os.clock() >= deadline or ctx.claimLost
    if ctx.recovering or not ctx:alive() then return false end
    local outcome = {requestId = ctx:id(), eventId = claim.eventId, token = claim.token,
        status = "failed", stingers = 0, rewardKnown = false, reason = "target_missing",gifted=claim.gifted}
    if not model then return finishOutcome(outcome) end
    local confirmed = false
    local reward = modules["shared/rewards"].new(stingers())
    local nextSample, vanishedAt, lastCharacter = 0, nil, player.Character
    local respawns = 0
    local function confirmDeath()
        reward:confirm()
        confirmed = true
    end
    ctx:connect("combat:dead", humanoid.Died, confirmDeath)
    ctx:connect("combat:health", humanoid.HealthChanged, function(h) if h <= 0 then confirmDeath() end end)
    bindHazards()
    deadline = os.clock() + 600
    ctx:setStatus("FIGHTING", "Vicious Bee" .. (level and (" · Lv " .. level) or ""))
    while ctx:alive() and os.clock() < deadline and not ctx.claimLost and not ctx.recovering and not ctx.config.pauseHopping do
        if confirmed or humanoid.Health <= 0 then confirmDeath(); break end
        if not model.Parent then
            vanishedAt = vanishedAt or os.clock()
            reward:observe(stingers())
            if reward:positiveRecent() then confirmDeath(); break end
            stopMovement()
            walking:stop()
            if os.clock() - vanishedAt > 1.5 then outcome.reason = "target_disappeared_without_confirmation"; break end
        else
            vanishedAt = nil
            local target = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChildWhichIsA("BasePart")
            if ctx.config.killMode == "walk" and target then
                stopMovement()
                walking:step(target.Position, hazards)
                ctx:setStatus("FIGHTING", (ctx.combatDetail or "Walking") .. " · Lv " .. tostring(level or "?"))
                if player.Character ~= lastCharacter then respawns = respawns + 1; lastCharacter = player.Character end
            else
                walking:stop()
                local move = startMovement()
                if move and target then
                    ctx:setStatus("FIGHTING", "Vicious Bee" .. (level and (" · Lv " .. level) or ""))
                    if player.Character ~= lastCharacter then respawns = respawns + 1; lastCharacter = player.Character end
                    move.position.Position = safePosition(target.Position, move.root.Position)
                    local flat = Vector3.new(target.Position.X, move.root.Position.Y, target.Position.Z)
                    if (flat - move.root.Position).Magnitude > 0.2 then move.orientation.CFrame = CFrame.lookAt(move.root.Position, flat) end
                else
                    stopMovement()
                    ctx:setStatus("RESPAWNING", "Claim preserved")
                end
            end
            if os.clock() >= nextSample then
                reward:observe(stingers())
                nextSample = os.clock() + 0.5
            end
        end
        ctx:wait(0.2)
    end
    endFight()
    if not ctx:alive() then return false end
    if ctx.recovering or ctx.config.pauseHopping then return false end
    if ctx.claimLost then outcome.reason = "claim_lost"
    elseif not confirmed and os.clock() >= deadline then outcome.reason = "hunt_timeout" end
    if confirmed and not ctx.claimLost then
        outcome.status, outcome.reason = "killed", nil
        ctx:setStatus("REWARD", "Waiting for inventory update")
        local rewardDeadline = os.clock() + 8
        repeat
            reward:observe(stingers())
            if reward:settled() then break end
            ctx:wait(0.3)
        until not ctx:alive() or os.clock() >= rewardDeadline
        outcome.stingers, outcome.rewardKnown = reward:result()
    end
    outcome.respawns = respawns
    return finishOutcome(outcome)
end

ctx.debug = {stingers = stingers, claimHive = claimHive, character = character, stopMovement = stopMovement}
ctx:watchDisconnect(function(token)
    ctx.recovering = true
    checkpoint()
    endFight()
    ctx:setStatus("RECONNECTING", "Restoring current server")
    while token.alive() and ctx.config.autoRejoin~=false do
        local started, failure = ctx:teleport(game.JobId, {claim = ctx.currentClaim, sessionId = stats.sessionId,
            pendingOutcome = ctx.pendingOutcome, rejoin = true})
        if started then
            while token.alive() and ctx.teleporting do ctx:wait(0.1) end
            failure = ctx.teleportFailure
        end
        ctx:wait(type(failure) == "table" and failure.retryDelay or 2)
    end
    ctx.recovering=false
end)
ctx:spawn("hud", function(token)
    while token.alive() do
        stats.activeSearchers = ctx.activeSearchers
        hud:update(ctx.state, ctx.detail, stats)
        ctx:wait(1)
    end
end)
ctx:spawn("lease", function(token)
    while token.alive() do
        local claim = ctx.currentClaim
        if claim then
            local response = ctx:rpc("renew", {jobId = claim.jobId, eventId = claim.eventId, token = claim.token}, 2)
            if ctx.currentClaim == claim then
                if response and response.ok then
                    claim.expiresAt = response.expiresAt or claim.expiresAt
                    ctx.claimLost = false
                elseif response or (claim.expiresAt and ctx:now() >= claim.expiresAt) then
                    ctx.claimLost = true
                    stopMovement()
                end
            end
        end
        ctx:wait(20)
    end
end)
local function controllerStep()
        if ctx.config.pauseHopping then ctx:setStatus("PAUSED", "Fleet paused · settings available"); ctx:wait(0.5); return end
        if ctx.recovering then ctx:wait(0.5); return end
        local claim = ctx.currentClaim
        if claim then
            ctx:setStatus("VERIFYING_CLAIM", "Restoring assignment")
            local response = ctx:rpc("renew", {jobId = claim.jobId, eventId = claim.eventId, token = claim.token})
            if response and response.ok then
                claim.expiresAt, ctx.claimLost = response.expiresAt or claim.expiresAt, false
                if claim.jobId ~= game.JobId then
                    for _ = 1, 3 do
                        while ctx:alive() and not ctx:readyForTeleport() do
                            ctx:setStatus("LOADING", "Destination reserved; waiting for player readiness")
                            ctx:wait(0.1)
                        end
                        if not ctx:alive() then return end
                        ctx:setStatus("HOPPING", "Joining assigned server")
                        local started, failure = ctx:teleport(claim.jobId, {claim = claim, sessionId = stats.sessionId})
                        if started then
                            while ctx:alive() and ctx.teleporting do ctx:wait(0.1) end
                            failure = ctx.teleportFailure
                        end
                        if not ctx:alive() then return end
                        ctx:wait(type(failure) == "table" and failure.retryDelay or 1)
                    end
                    finishOutcome({requestId = ctx:id(), eventId = claim.eventId, token = claim.token,
                        status = "failed", reason = "teleport_failed", stingers = 0})
                else
                    hunt(claim)
                end
            elseif response then
                ctx.currentClaim = nil; ctx.claimLost = true; checkpoint()
            else
                ctx:setStatus("RECOVERING", "Waiting for backend")
                ctx:wait(2)
            end
        else
            if nectar:step() then return end
            if sprouts:step() then return end
            ctx:setStatus("SEARCHING", "Waiting for a live target")
            local result = ctx:rpc("claim", {requestId = ctx:id()}, 2)
            if result and result.ok and result.jobId then
                ctx.currentClaim, ctx.claimLost = result, false
                checkpoint()
            else
                if not result or not result.ok then ctx:setStatus("RECOVERING", "Queue unavailable") end
                if result and result.ok and solo then solo:step()end
                ctx:wait(math.clamp(tonumber(ctx.config.pollSeconds) or 1, 0.5, 5) + math.random() * 0.15)
            end
        end
end
ctx:spawn("controller", function(token)
    if resume.pendingOutcome then finishOutcome(resume.pendingOutcome) end
    while token.alive() do
        local ok, result = pcall(controllerStep)
        if not ok and ctx:alive() then
            endFight()
            ctx:reportError("killer controller", result)
            ctx:wait(1)
        end
    end
end)
saveStats()
