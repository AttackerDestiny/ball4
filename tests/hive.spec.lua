-- Run with: lua tests/hive.spec.lua
-- Simulate character/tween events to verify actual ownership and restoration.
local function fixture(options)
    options = options or {}
    local clock, queue, tweens, remoteCalls = 0, {}, {}, 0
    local function spawn(fn) table.insert(queue, {thread = coroutine.create(fn), wake = clock}) end
    local function signal()
        local listeners = {}
        return {
            Connect = function(_, callback)
                local connection = {active = true, fn = callback, Disconnect = function(self) self.active = false end}
                table.insert(listeners, connection); return connection
            end,
            Fire = function(_, ...)
                for _, connection in ipairs(listeners) do if connection.active then connection.fn(...) end end
            end,
        }
    end
    local vectorMt = {}
    local function vector(x, y, z) return setmetatable({X = x or 0, Y = y or 0, Z = z or 0}, vectorMt) end
    vectorMt.__sub = function(a, b) return vector(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
    vectorMt.__add = function(a, b) return vector(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
    vectorMt.__index = function(v, key)
        if key == "Magnitude" then return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) end
    end
    local frameMt = {__mul = function(a, b) return {Position = a.Position + b.Position} end}
    local function frame(x, y, z) return setmetatable({Position = vector(x, y, z)}, frameMt) end
    local function instance(class, props)
        local object = props or {}; object.Parent = true
        object.IsA = function(_, wanted) return wanted == class end
        object.FindFirstChild = function(self, name) return self.children and self.children[name] or nil end
        object.FindFirstChildOfClass = function(self, name)
            for _, child in pairs(self.children or {}) do if child:IsA(name) then return child end end
        end
        return object
    end
    local root = instance("BasePart", {Name = "HumanoidRootPart", Position = vector(0, 0, 0), Anchored = false, CanCollide = true})
    setmetatable(root,{__newindex=function(t,k,v)
        if k=="CFrame"then rawset(t,"Position",v.Position)end
        rawset(t,k,v)
    end})
    local torso = instance("BasePart", {Name = "Torso", CanCollide = false})
    local humanoid = instance("Humanoid", {Health = 100, AutoRotate = true, WalkSpeed = 16})
    function humanoid:MoveTo(destination) if not options.slow then root.Position = destination end end
    local character = instance("Model", {children = {HumanoidRootPart = root, Humanoid = humanoid, Torso = torso}, DescendantAdded = signal()})
    character.QueryDescendants = function() return {root, torso} end
    local player = {Character = character}
    local owner, playerRef = {Value = nil}, {Value = nil}
    local hive = instance("Model", {children = {Owner = owner, Phase = {Value = "Idle"}, HiveID = {Value = 2}}})
    local platformPart = instance("BasePart", {Position = vector(30, 0, 0), CFrame = frame(30, 0, 0)})
    local platform = instance("Model", {children = {Hive = {Value = hive}, Platform = platformPart, PlayerRef = playerRef}})
    local platforms = {GetChildren = function() return {platform} end}
    local remote = instance("RemoteEvent")
    remote.FireServer = function(_, hiveId)
        assert(hiveId == 2); remoteCalls = remoteCalls + 1
        if options.remoteError then error("remote failure") end
        if options.confirm ~= false then
            if options.confirmAfter then spawn(function()coroutine.yield(options.confirmAfter);owner.Value,playerRef.Value=player,player end)
            else owner.Value,playerRef.Value=player,player end
        end
    end
    local workspace = {FindFirstChild = function(_, name)
        return name == "HivePlatforms" and clock >= (options.hiveAfter or 0) and platforms or nil
    end}
    local services = {
        ReplicatedStorage = {FindFirstChild = function(_, name)
            return name == "Events" and {FindFirstChild = function(_, key)
                return key == "ClaimHive" and clock >= (options.remoteAfter or 0) and remote or nil
            end} or nil
        end},
        TweenService = {Create = function(_, target, tweenInfo, properties)
            local tween = {Completed = signal(), duration = tweenInfo.Time, cancels = 0, destroys = 0}
            function tween:Play()
                spawn(function()
                    coroutine.yield(self.duration)
                    if not self.cancelled and not options.slow then
                        target.Position = properties.CFrame.Position
                        self.Completed:Fire("Completed")
                    end
                end)
            end
            function tween:Cancel() self.cancels = self.cancels + 1; self.cancelled = true; self.Completed:Fire("Cancelled") end
            function tween:Destroy() self.destroys = self.destroys + 1 end
            table.insert(tweens, tween)
            return tween
        end},
    }
    local ctx = {player = player, services = services, config = {}, active = true, cleanup = {}, connections = {}}
    function ctx:alive() return self.active end
    function ctx:wait(seconds) coroutine.yield(seconds or 0); return self.active end
    function ctx:setStatus(state, detail) self.state, self.detail = state, detail end
    function ctx:addCleanup(callback) table.insert(self.cleanup, callback) end
    function ctx:disconnect(name)
        if self.connections[name] then self.connections[name]:Disconnect(); self.connections[name] = nil end
    end
    function ctx:connect(name, source, callback)
        self:disconnect(name)
        self.connections[name] = source:Connect(callback); return self.connections[name]
    end
    function ctx:stop()
        self.active = false
        for name in pairs(self.connections) do self:disconnect(name) end
        for _, callback in ipairs(self.cleanup) do callback() end
    end
    local environment = setmetatable({
        identifyexecutor=options.arceus and function()return "Arceus X"end or nil,
        game=options.arceus and {GetService=function()error("Arceus must not start pathfinding")end}or nil,
        workspace = workspace, os = {clock = function() return clock end},
        math = setmetatable({clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end}, {__index = math}),
        Vector3 = {zero = vector(), new = vector}, CFrame = {new = frame}, TweenInfo = {new = function(duration) return {Time = duration} end},
        Enum = {EasingStyle = {Linear = "Linear"}, PlaybackState = {Completed = "Completed"}},
    }, {__index = _G})
    local module = assert(loadfile("src/shared/hive.lua", "t", environment))()
    local function run(fn)
        spawn(fn)
        while #queue > 0 do
            table.sort(queue, function(a, b) return a.wake < b.wake end)
            local item = table.remove(queue, 1); clock = item.wake
            assert(clock < 30, "test exceeded deadline")
            local ok, wait = coroutine.resume(item.thread); assert(ok, wait)
            if coroutine.status(item.thread) ~= "dead" then item.wake = clock + (wait or 0); table.insert(queue, item) end
        end
    end
    return {ctx = ctx, module = module, root = root, torso = torso, humanoid = humanoid, character = character,
        tweens = tweens, run = run, spawn = spawn, signal = signal, instance = instance,
        remoteCalls = function() return remoteCalls end}
end

local total = 0
local function test(name, fn) fn(); total = total + 1; print("ok " .. total .. " - " .. name) end
local function restored(f)
    assert(f.root.Anchored == false and f.root.CanCollide == true)
    assert(f.torso.CanCollide == false and f.humanoid.AutoRotate == true)
    assert(not f.ctx._hiveApproach and not f.ctx._hiveBusy)
end

test("verified hive claim tweens directly to the platform and restores physics", function()
    local f = fixture()
    f.run(function()
        assert(f.module.claim(f.ctx))
        assert(f.remoteCalls() == 1 and #f.tweens == 1)
        restored(f)
    end)
end)

test("stopping during approach restores original character properties", function()
    local f = fixture({slow = true})
    f.run(function()
        f.spawn(function()
            f.ctx:wait(0.1)
            assert(f.root.Anchored and not f.root.CanCollide and not f.humanoid.AutoRotate)
            f.ctx:stop()
            restored(f)
        end)
        assert(not f.module.claim(f.ctx))
        restored(f)
        assert(f.remoteCalls() == 0 and #f.tweens == 1 and f.tweens[1].cancels==1)
    end)
end)

test("overlapping calls share one approach instead of re-anchoring root", function()
    local f = fixture()
    local secondResult
    f.run(function()
        f.spawn(function() f.ctx:wait(0.05); secondResult = f.module.claim(f.ctx) end)
        assert(f.module.claim(f.ctx))
        f.ctx:wait(0.1)
        assert(secondResult == true and #f.tweens == 1 and f.remoteCalls() == 1)
        restored(f)
    end)
end)

test("remote exception restores anchor and permits future claims", function()
    local f = fixture({remoteError = true})
    f.run(function()
        assert(not f.module.claim(f.ctx))
        assert(f.ctx.hiveAttempt.state == "error")
        restored(f)
    end)
end)

test("unconfirmed remote never counts a successful claim", function()
    local f = fixture({confirm = false})
    f.run(function()
        assert(not f.module.claim(f.ctx))
        assert(not f.ctx.hiveAttempt.owned and f.remoteCalls() == 1)
        restored(f)
    end)
end)

test("character arriving before hive models and remote waits for replication", function()
    local f = fixture({hiveAfter = 0.7, remoteAfter = 1.2})
    f.run(function()
        f.spawn(function()
            f.ctx:wait(0.4)
            assert(not f.root.Anchored and #f.tweens == 0 and f.remoteCalls() == 0)
        end)
        assert(f.module.claim(f.ctx))
        assert(f.ctx.hiveAttempt.elapsed >= 1.2 and f.remoteCalls() == 1)
        restored(f)
    end)
end)

test("missing hive data stays bounded and stopping its wait changes no physics", function()
    local f = fixture({hiveAfter = 100})
    f.run(function()
        assert(not f.module.claim(f.ctx))
        assert(f.ctx.hiveAttempt.elapsed >= 22 and f.ctx.hiveAttempt.elapsed < 22.2)
        assert(#f.tweens == 0 and f.remoteCalls() == 0)
        restored(f)
    end)
    f = fixture({remoteAfter = 100})
    f.run(function()
        f.spawn(function() f.ctx:wait(0.2); f.ctx:stop() end)
        assert(not f.module.claim(f.ctx))
        assert(f.ctx.hiveAttempt.state == "cancelled" and #f.tweens == 0)
        restored(f)
    end)
end)

test("slow hive replication receives one claim request and settles before hunting",function()
    local f=fixture({confirmAfter=2.5})
    f.ctx.checkpoints={}
    function f.ctx:checkpoint(stage)table.insert(self.checkpoints,stage)end
    f.run(function()
        assert(f.module.claim(f.ctx));assert(f.remoteCalls()==1)
        assert(f.ctx.hiveAttempt.elapsed>=4.5)
        assert(f.ctx.checkpoints[#f.ctx.checkpoints]=='hive_settled')
        restored(f)
    end)
end)
test("Arceus uses the same direct tween without walking or pathfinding",function()
    local f=fixture({arceus=true})
    f.run(function()
        assert(f.module.claim(f.ctx))
        assert(f.remoteCalls()==1 and #f.tweens==1 and f.root.Position.X==30)
        restored(f)
    end)
end)
test("death during tween cancels movement without claiming",function()
    local f=fixture({slow=true})
    f.run(function()
        f.spawn(function()f.ctx:wait(.1);f.humanoid.Health=0 end)
        assert(not f.module.claim(f.ctx))
        assert(f.remoteCalls()==0 and f.tweens[1].cancels==1)
        restored(f)
    end)
end)
test("a character part added during a tween is restored on cancellation",function()
    local f=fixture({slow=true})
    f.run(function()
        f.spawn(function()
            f.ctx:wait(.1)
            local part=f.instance('BasePart',{CanCollide=true})
            f.character.DescendantAdded:Fire(part)
            assert(not part.CanCollide)
            f.ctx:stop()
            assert(part.CanCollide)
        end)
        assert(not f.module.claim(f.ctx))
    end)
end)
print("Passed " .. total .. " hive behavior tests")
