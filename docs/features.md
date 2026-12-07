# Nectar saving, walking combat and AFK quality

The implementation uses the supplied Atlas rewrite as a behavioral reference, with compact Vichop modules and direct game data inspection. The Atlas script is never executed or downloaded. The controller has one movement owner: planter maintenance runs between jobs; walking releases the flight constraints, and returning to flight releases walking commands. Character rotation/collisions are restored on cleanup. Existing claim and durable outcome handling are retained.

## Nectar saving

Settings select one nectar, one planter and one matching field. There is no adaptive nectar/cycle scheduler. Supported nectar types are Comforting, Invigorating, Motivating, Refreshing and Satisfying. Available regular planter choices run from Paper through Plenty. Harvest modes are `either` (two hours or full), `time` (two hours) and `full` (100%). Paper and other non-reusable planters consume inventory normally; no purchases are made automatically.

The selected planter is resolved from `LocalPlanters.CheckForNearbyHarvestablePlanters` data using the executor upvalue API. It must be active and owned locally. An unavailable API is shown as a maintenance status, without issuing requests. Live growth and game-defined planter types are used, and the per-account `vichop_nectar_<UserId>.json` stores the lifecycle across joins. First observation of an existing planter estimates its initial age from growth; newly planted timers begin at verified placement. Growth reset starts a fresh lifecycle. Maintenance checks at most every 15 seconds while idle. Harvesting and planting send one request then wait for observable state confirmation; no ordinary inspection harvests a planter. Maintenance is bounded and does not run over an active hunt.

## Walking and flames

Walking identifies the target field by its geometry, clamps goals within it, gives impale/Rage/Flame Fuel tokens priority, and uses movement progress with bounded pathfinding retries when blocked. Tokens are physically approached; a collection attempt is not reported as a confirmed reward. Spike warnings divert the next walking goal. Personal `LocalFlames` FX data supplies short-lived ordinary/dark flame state; other players' flames and expired flames are ignored. The character faces an ordinary flame within range while activating its collector (or the normal ToolCollect request). Actual conversion to dark flame remains controlled by the game and requires Dark Scythe. Mode changes release the previous movement owner.

## Validation

Automated checks cover harvest boundaries and malformed selections, ownership, occupied slots, unavailable inventory, persisted age/reset, token URL normalization and priority, field scope, flame ownership/expiry/dark updates, hazard rejection, stop cleanup, visual preservation/restoration, and settings persistence/debounce. The existing backend, hive, transport, reward and movement tests also pass.

Both connected Mac clients loaded the AFK preset with hopping paused. The killer showed 30 FPS via the executor cap and no Vichop errors. A live walking pilot made 20 MoveTo updates over eight seconds in Dandelion Field; sampled positions stayed on the ground and moved around the field. Live planter inspection read the owned Petal/Hydroponic/Pesticide planters and correctly decided that the small Petal growth was not ready to harvest. The settings panel was inspected visually, and a combat selector change was observed both in runtime state and saved account JSON.

No live Vicious Bee was present during these feature tests. The test account used Tide Popper, so a real high-level walking kill and actual dark-flame conversion were not observed. The two-hour harvest/replant cycle was checked with deterministic fixtures rather than waiting two hours or harvesting the user's immature planters. The searcher had no Paper planter inventory for an independent placement test. Delta Android execution remains unverified. These limits are separate from the earlier live kills recorded in validation.md.

The test clients are left paused, with nectar saving OFF. The removed Mac Vichop autoexecute file is left untouched. Use the same owner loader for updates, then configure the feature in SETTINGS and select RUNNING when ready.

## Unified room coordination

The application owns one WindUI window and starts no role controller until you apply a room profile. `Main account` and `Searcher` roles share one room key. Main controls minimum/maximum Vicious level, gifted-only filtering, maximum server population and hop delay. Searchers can use Main settings or local overrides, save a find and hold the server for Main, or continue hopping. Backend room membership is normalized and identity-scoped; a device enrolled in one room cannot silently move to another. Room peer presence and target arrival are heartbeat-based. The app is lazy-loaded after the initial loader, and the old compact status dock remains for when the full interface is closed.

## Hive compatibility

The hive approach no longer uses a TweenService callback or anchors the HumanoidRootPart. It calls Humanoid:MoveTo at bounded intervals, waits for arrival, fires the claim request only after the platform/remote are present, and restores the saved WalkSpeed, rotation and collision properties. This is the Arceus X compatibility path; no live Arceus client was available for confirmation in this run.

## Unified loader continuation

The unified source is cached before room selection and queued once per server on supported executors. A repeated loader execution refreshes the cache without stacking queue entries. Role teleport retries reuse that queue, and the queued entry falls back to the staged file. Opiumware keeps its existing autoexecute path without native queueing. This resumes saved room/role preferences after teleports; reopening a fully terminated Roblox process still requires the executor to run the loader through its own autoexecute feature. Intermittent killer-only Arceus X hop freezes remain unverified without a live reproduction; a continuation handler does not fix a native process lock.

## Arceus hop/claim diagnostics

A live Arceus X 2.4.4 run reproduced a stalled transition with repeated `Script:567 recursive` frames and long CorePackages execution warnings. Those frames do not by themselves identify hive code or prove a native executor cause. A later file checkpoint recorded Main calling teleport at runtime age 1.50 seconds; Main now requires at least eight seconds of arrival settling before another hop. Searcher timing is unchanged.

Hive claiming now sends one request and waits for ownership rather than retrying the request during bee replication. It restores ordinary character physics before that request, leaves ground collisions enabled during MoveTo, and waits briefly after ownership. Cosmetic DescendantAdded changes run in delayed, bounded batches rather than inside game model-construction callbacks. Saved per-account checkpoints identify application startup, teleport call, hive approach, remote send/return, ownership, and settling. No credentials or room key are included in checkpoints. These changes passed deterministic checks; the full post-hop hive freeze is still under live investigation.

Live follow-up: a fresh Arceus X hive claim completed in 3.51 seconds, with the remote fired once, ownership verified and the client still responsive. A blocked walking approach was separately observed and now uses Humanoid pathfinding around obstacles. This demonstrates one successful claim, not yet long-run post-hop stability.

The comparison without Android MCP startup also reproduced the recursive startup warning. The next isolation step uses the verified Arceus Autoexec folder instead of its native teleport queue; the phone handler is installed with exact readback verification and a workspace marker. Other executors retain queue fallback. A native process lock still cannot be recovered by Lua itself.

The verified Autoexec comparison made more arrivals but later stalled at a hive pathfinding checkpoint. Arceus hive approach now uses one root-position update before the single verified claim; it skips pathfinding, TweenService, anchoring and collision rewriting. Other executors retain ordinary Humanoid/pathfinding approach. This is an executor-specific mitigation; sustained claim/hop stability remains under test.

A fresh Arceus direct-approach test moved from 59 studs away, fired exactly one remote and verified ownership after 2.67 seconds. MCP remained responsive after settling. Main was resumed for another hop; this single claim result does not establish long-run stability.


## December 6: UI opening, reconnect and hive approach

The interface now builds only the selected page, yields between controls, and caches completed pages. Connection recovery checks error events and the visible native ErrorPrompt without relying on its language. Rejoin bypasses character/loading gates while preserving retry backoff, request draining, cached continuation, claims and pending outcomes. Auto rejoin starts enabled and can be disabled in Performance. It cannot restart a frozen or terminated Roblox process. Hive claiming now uses a direct tween on all executors, with bounded duration, cancellation cleanup and a single verified claim request.

Focused Lua simulations cover page selection/caching, early-loading reconnect, localized prompts, duplicate recovery, tween cancellation, and ownership verification. Luau compilation passed. No Roblox client was connected for live validation of this update.

## Reset session

Main's Overview includes **Reset session**. It clears total and session kills, stingers, gifted kills and the elapsed-time clock, and saves a new session ID. The large kill and stinger cards update to zero immediately. Recorded kill IDs are retained so an old outcome replay cannot restore the cleared counters. An active hunt continues and its next result belongs to the new session. If an outcome is still being saved or a server transition is in progress, the button asks the user to wait. A failed file save leaves the displayed counters unchanged.

## Searcher arrival and target handoff

An unexpected server arrival now requests a reservation for its actual JobId without using the expected destination's token. The backend still rejects another device's reservation, recent visits and active targets. Only an actual refusal makes the Searcher skip that server. Previously, an expected/actual JobId mismatch disabled publication for the whole arrival, even if a live Vicious Bee was present.

When the target server has fewer than six players, publication makes the find immediately claimable by Main. Searcher departure is still required before a full server becomes claimable. This prevents a stalled Searcher teleport from hiding a reported find until it expires. The selected save/hold setting still controls whether the Searcher waits for Main or keeps hopping.

The live backend showed destination allocations continuing with very few accepted arrivals, plus a level-six find expiring without a departure or claim. Destination receipts covered twenty minutes; accepted visit records are retained for ten minutes. These observations motivated the changes, but no Roblox client was connected for a direct runtime probe. Focused controller and room tests cover reservation conflicts and claiming before departure when a slot is open.
