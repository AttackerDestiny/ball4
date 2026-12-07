local Session = {}

function Session.reset(ctx, stats)
    if not ctx:alive() then return false, "This session is no longer active." end
    if ctx.pendingOutcome then return false, "Finish saving the current result before resetting." end
    if ctx.teleporting or ctx.teleportPreparing then return false, "Wait for the server transition to finish." end
    local nextStats = {}
    for key, value in pairs(stats) do nextStats[key] = value end
    nextStats.sessionKills, nextStats.sessionStingers, nextStats.sessionGiftedKills = 0, 0, 0
    nextStats.startedAt = os.time()
    nextStats.sessionStartedAt = nextStats.startedAt
    nextStats.sessionId, nextStats.updatedAt = ctx:id(), nextStats.startedAt
    nextStats.lastResult = "Session reset"
    -- Save before updating the shared table used by the controller and HUD.
    -- Keep lifetime totals and countedEvents so old receipts stay counted.
    if not ctx:writeJson("vichop_stats.json", nextStats) then
        return false, "Could not save the reset. Session counters are unchanged."
    end
    for key, value in pairs(nextStats) do stats[key] = value end
    return true, "Session reset · lifetime totals kept."
end

return Session
