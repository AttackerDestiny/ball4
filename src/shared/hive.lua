-- Direct hive tween; one verified claim request followed by replication settling.
local Hive = {}
local function checkpoint(ctx,stage,values)
    if type(ctx.checkpoint)=="function"then ctx:checkpoint(stage,values)end
end

local function partsOf(model)
    local ok, parts = pcall(function() return model:QueryDescendants("BasePart") end)
    if not ok or type(parts) ~= "table" then
        ok, parts = pcall(function() return model:GetDescendants() end)
    end
    if not ok or type(parts) ~= "table" then return {} end
    return parts
end

local function owned(ctx)
    local platforms = workspace:FindFirstChild("HivePlatforms")
    if not platforms then return nil end
    for _, platform in ipairs(platforms:GetChildren()) do
        local reference = platform:FindFirstChild("Hive")
        local hive = reference and reference.Value
        local owner = hive and hive:FindFirstChild("Owner")
        local playerRef = platform:FindFirstChild("PlayerRef")
        if hive and ((owner and owner.Value == ctx.player) or (playerRef and playerRef.Value == ctx.player)) then
            return hive
        end
    end
    return nil
end

local function available(platform, hive)
    if not platform.Parent or not hive.Parent then return false end
    local playerRef, owner, phase = platform:FindFirstChild("PlayerRef"), hive:FindFirstChild("Owner"), hive:FindFirstChild("Phase")
    return playerRef ~= nil and playerRef.Value == nil and (not owner or owner.Value == nil)
        and (not phase or phase.Value == "Idle")
end

local function restore(ctx, record)
    if not record or record.restored then return end
    record.restored = true
    ctx:disconnect("hive:tween")
    ctx:disconnect("hive:part")
    if record.tween then
        -- Disconnect first: a cancellation event must not overwrite success.
        pcall(record.tween.Cancel, record.tween)
        pcall(record.tween.Destroy, record.tween)
        record.tween = nil
    end
    if record.humanoid and record.walkSpeed ~= nil and record.humanoid.Parent then
        pcall(function() record.humanoid.WalkSpeed = record.walkSpeed end)
    end
    if record.root.Parent then
        record.root.Anchored = record.anchored
        record.root.AssemblyLinearVelocity = Vector3.zero
        record.root.AssemblyAngularVelocity = Vector3.zero
    end
    if record.humanoid.Parent then record.humanoid.AutoRotate = record.autoRotate end
    for part, original in pairs(record.collisions) do
        if part.Parent then part.CanCollide = original end
    end
    if ctx._hiveApproach == record then ctx._hiveApproach = nil end
end

local function nearest(ctx, root)
    local platforms = workspace:FindFirstChild("HivePlatforms")
    if not platforms then return nil end
    local best, bestHive, bestPart, distance
    for _, platform in ipairs(platforms:GetChildren()) do
        local reference = platform:FindFirstChild("Hive")
        local hive = reference and reference.Value
        local part = platform:FindFirstChild("Platform")
        if hive and part and part:IsA("BasePart") and available(platform, hive) then
            local delta = (root.Position - part.Position).Magnitude
            if not distance or delta < distance then
                best, bestHive, bestPart, distance = platform, hive, part, delta
            end
        end
    end
    return best, bestHive, bestPart, distance
end

function Hive.claim(ctx)
    if not ctx:alive() then return false end
    if ctx._hiveBusy then
        local untilClock = os.clock() + 7
        while ctx:alive() and ctx._hiveBusy and os.clock() < untilClock do ctx:wait(0.05) end
        return ctx:alive() and owned(ctx) ~= nil
    end
    if owned(ctx) then
        ctx.hiveAttempt = {state = "already_owned", owned = true, remoteFired = false}
        return true
    end
    if ctx.hiveRetryAt and os.clock()<ctx.hiveRetryAt then return false end
    if ctx._hiveApproach then return false end
    ctx._hiveBusy = true
    if not ctx._hiveCleanupInstalled then
        ctx._hiveCleanupInstalled = true
        ctx:addCleanup(function()
            restore(ctx, ctx._hiveApproach)
            ctx._hiveBusy = false
        end)
    end
    ctx:setStatus("CLAIMING_HIVE", "Preparing bees")
    local started, deadline = os.clock(), os.clock() + 22
    checkpoint(ctx,"hive_waiting")
    local debug = {state = "waiting", finished = false, remoteFired = false, owned = false}
    ctx.hiveAttempt = debug
    local ok, result = xpcall(function()
        for _ = 1, 2 do
            if not ctx:alive() or os.clock() >= deadline then break end
            if owned(ctx) then return true end
            local model, humanoid, root
            repeat
                model = ctx.player.Character
                humanoid = model and model:FindFirstChildOfClass("Humanoid")
                root = model and model:FindFirstChild("HumanoidRootPart")
                if humanoid and humanoid.Health > 0 and root then break end
                if not ctx:wait(0.05) then return false end
            until os.clock() >= deadline
            if not humanoid or humanoid.Health <= 0 or not root or not ctx:alive() or os.clock() >= deadline then break end
            local platform, hive, part, distance, remote
            -- The character can arrive before the hive models or claim remote.
            -- Wait inside the existing deadline without anchoring an old root.
            repeat
                platform, hive, part, distance = nearest(ctx, root)
                local events = ctx.services.ReplicatedStorage:FindFirstChild("Events")
                remote = events and events:FindFirstChild("ClaimHive")
                if platform and remote and remote:IsA("RemoteEvent") then break end
                debug.state = not platform and "no_available_hive" or "remote_unavailable"
                if not ctx:wait(0.1) then return false end
            until os.clock() >= deadline or ctx.player.Character ~= model or humanoid.Health <= 0
            if not platform or not remote or not remote:IsA("RemoteEvent") or not ctx:alive()
                or os.clock() >= deadline or ctx.player.Character ~= model or humanoid.Health <= 0 then break end
            local record = {character = model, root = root, humanoid = humanoid, anchored = root.Anchored,
                autoRotate = humanoid.AutoRotate, walkSpeed = humanoid.WalkSpeed, collisions = {}, finished = false}
            ctx._hiveApproach = record
            debug.distance, debug.state = math.floor(distance + 0.5), "approaching"
            local function noclip(item)
                if not item:IsA("BasePart") or record.restored then return end
                if record.collisions[item] == nil then record.collisions[item] = item.CanCollide end
                item.CanCollide = false
            end
            checkpoint(ctx,"hive_approach",{distance=distance})
            local destination = part.CFrame * CFrame.new(0, 3.25, 0)
            local speed = math.clamp(tonumber(ctx.config.hiveTweenSpeed) or 90, 25, 150)
            local duration = math.clamp((root.Position - destination.Position).Magnitude / speed, 0.1, 12)
            if distance > 8 then
                humanoid.AutoRotate = false
                root.Anchored = true
                for _,item in ipairs(partsOf(model)) do noclip(item) end
                ctx:connect("hive:part", model.DescendantAdded, noclip)
                record.tween = ctx.services.TweenService:Create(root,
                    TweenInfo.new(duration, Enum.EasingStyle.Linear), {CFrame = destination})
                record.tween:Play()
            end
            local untilClock = math.min(deadline, os.clock() + duration + 0.75)
            while ctx:alive() and ctx.player.Character == model and humanoid.Health > 0
                and root.Parent and part.Parent and available(platform,hive) and os.clock() < untilClock do
                if (root.Position - part.Position).Magnitude <= 8 then record.finished = true; break end
                ctx:wait(0.05)
            end
            debug.finished = record.finished
            debug.rootDistance = root.Parent and math.floor((root.Position - part.Position).Magnitude + 0.5) or nil
            if not ctx:alive() then return false end
            if record.finished and root.Parent and ctx.player.Character == model and humanoid.Health > 0
                and debug.rootDistance and debug.rootDistance <= 8 and available(platform, hive) then
                debug.state = "verifying"
                local hiveId = hive:FindFirstChild("HiveID")
                if hiveId then
                    -- Restore ordinary physics before asking the server to load
                    -- bees. One request; a slow response must not trigger a burst.
                    restore(ctx,record)
                    checkpoint(ctx,"hive_remote_before")
                    remote:FireServer(hiveId.Value)
                    debug.remoteFired=true
                    checkpoint(ctx,"hive_remote_returned")
                    local verifyUntil=math.min(deadline,os.clock()+6)
                    while ctx:alive()and ctx.player.Character==model and os.clock()<verifyUntil do
                        if owned(ctx)then
                            checkpoint(ctx,"hive_owned")
                            ctx:setStatus("LOADING_BEES","Hive claimed · letting bees load")
                            local settleUntil=math.min(deadline,os.clock()+2)
                            while ctx:alive()and os.clock()<settleUntil do ctx:wait(.1)end
                            checkpoint(ctx,"hive_settled")
                            return ctx:alive()
                        end
                        ctx:wait(.15)
                    end
                end
                return false
            else
                debug.state = record.finished and "destination_changed" or "approach_incomplete"
            end
            restore(ctx, record)
            if owned(ctx) then return true end
        end
        return false
    end, function(reason) return tostring(reason) end)
    restore(ctx, ctx._hiveApproach)
    ctx._hiveBusy = false
    debug.elapsed = math.floor((os.clock() - started) * 100) / 100
    debug.owned = ok and result == true
    if not debug.owned then ctx.hiveRetryAt=os.clock()+15 end
    if debug.owned then debug.state = "owned"
    elseif not ctx:alive() then debug.state = "cancelled"
    elseif not ok then debug.state, debug.error = "error", tostring(result):sub(1, 160)
    elseif debug.state == "verifying" then debug.state = "claim_unconfirmed" end
    return debug.owned
end

return Hive
