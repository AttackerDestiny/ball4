# Ball4

Atlas-informed planter management, token collection, and precise crosshair tracking integrated into Vichop.

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/AttackerDestiny/ball4/main/loader.lua?v=" .. os.time()))()
```

Uses the existing Vichop coordination backend and enrollment loader. Choose your room and role in the interface. Nectar settings include Manual slots, five timed cycles, nectar priorities and minimum hours, allowed planters, excluded fields, smoking protection and field rotation. Sprouts uses Atlas collectible events and rarity colors. Live Android gameplay has yet to be validated.

The implementation below does not yet include Atlas monthly reward routes, field degradation ranking, or per-slot multiple-field rotation. Those remain outstanding from the full Atlas planter port.

# Vichop

Vichop runs a Bee Swarm Simulator searcher and killer from two automatic Lua loaders. Each loader enrolls that account, saves its configuration and role script, starts the role, and sets up continuation after teleports.

The coordination backend is hosted in Singapore (`ap-southeast-1`) for the Vietnam and Hong Kong cloudphones. The production target is Delta on Android. Live Android behavior has not yet been verified; the connected Mac Opiumware client is a test environment.

## Start the scripts

The owner now has one complete paste-ready line. It opens the shared Vichop UI where you select Main or Searcher and enter one room key for the fleet:

| Role | Execute the line from |
| --- | --- |
| Killer | `.local/loaders/killer_loadstring.lua` |
| Searcher | `.local/loaders/searcher_loadstring.lua` |

They have this form; use the actual private URL from the corresponding file:

```lua
-- Killer
loadstring(game:HttpGet("YOUR_PRIVATE_KILLER_LOADER_URL?v=" .. os.time()))()
```

```lua
-- Searcher
loadstring(game:HttpGet("YOUR_PRIVATE_SEARCHER_LOADER_URL?v=" .. os.time()))()
```

Join Bee Swarm Simulator in Delta on each Android phone, then execute the appropriate line. The same searcher line is used on every searcher phone: the installer creates a separate credential for each local account installation. No configuration editing, token provisioning or source-file copying is needed on the phones. The installer detects the executor's HTTPS, file and queue-on-teleport functions and uses them for automatic continuation.

Teleports use the cached local role script without downloading the loader again. Re-execute the same line to install a published update. Healthy duplicate starts are ignored. If the Roblox process crashes, reopen Roblox and execute the line again; Lua cannot restart a process that has exited.

Keep the owner URLs private. Their downloaded installers contain a revocable role enrollment key, the project URL and publishable key. They contain no Supabase administrator key or account credential. Generated private loaders and links stay under ignored `.local/loaders/`; public support bundles contain no credentials.

## Killer controls

Open **SETTINGS** at the top right. Select **Fly above** or **Walk in field**. Walking prioritizes Vicious Bee impale tokens, Rage and Flame Fuel, avoids nearby spike warnings, faces your ordinary flames, and digs with the equipped collector. Dark flame conversion requires Dark Scythe; other collectors still dig but cannot gain that ability. Travel into a field may use a bounded aerial approach; combat inside the field uses Humanoid walking.

**Nectar saving** is disabled until you choose a nectar, planter, compatible field and harvest trigger, then enable it. It manages that explicit planter only, between hunts. Choose two hours, 100% growth, or whichever happens first. It confirms harvest/placement before changing its saved lifecycle, collects nearby drops, and replants the same selection. Other planter types and other players' planters are left alone. A selected planter already growing in an incompatible nectar field is reported instead of harvested. Full slots or unavailable inventory defer planting. Timers persist per account; for a planter first discovered after installation, its initial age is estimated from growth and its game-defined growth duration.

The **AFK low quality** preset is enabled for both roles: 30 FPS where supported, minimum graphics, hidden bee/flower visuals, muted sounds, disabled cosmetic effects and shadows, and simplified materials. Gameplay instances and collectible icons remain intact. Initialization is processed in batches and new visuals use event callbacks. Turning it off or stopping the runtime restores saved properties. This reduces rendering work; native client/executor hangs and all bee-loading script costs cannot be eliminated by visual settings.

**Fleet: PAUSED/RUNNING** pauses the killer without closing settings. Preferences are saved per account and survive hops and loader updates. See [feature validation](docs/features.md) for the tests and remaining live checks.

## Behavior

Searchers prepare their next exact server while looking for a living Vicious Bee. An empty scan needs no departure request. A confirmed target is published and its departure acknowledged before the searcher leaves. The killer claims a ready target, joins its exact server, confirms the death and settles the stinger reward before recording the result. Database leases prevent two phones from claiming the same destination or target.

- One elected searcher fetches Roblox public-server pages. Phones share the candidate cache, cursor and Roblox rate-limit cooldown.
- Searchers prefetch destinations and scan as monster data arrives. The default observation window is one second, but teleporting waits for `game:IsLoaded()` and at least four seconds since the Lua runtime started. Character and interface replication do not gate searcher hops. `minimumHopSeconds` can increase the settling interval from 4 to 30 seconds.
- Killer claims stay exclusive during transit and renew during the hunt. Polling uses short HTTPS requests.
- The native HUD shows role status. Killer totals persist in `vichop_stats.json`; account credentials and resume state stay in the executor workspace.
- Accepted outcome receipts remain available for 30 days to recover a lost response. Terminal jobs expire after one hour; other request receipts have shorter bounded retention.

Before a teleport, the runtime blocks new HTTP requests and waits up to 12 seconds for its outstanding native requests to finish. If requests remain, it retries preparation without teleporting. This and the searcher settling interval mitigate overlap during native client transitions; they have not established a fix for hangs observed in Mac Opiumware testing. Network requests, available destinations and Roblox teleports determine the full hop cycle time.

Supabase Free has database, compute and monthly egress limits. Measure provider usage with the actual fleet before scaling continuous operation. The [backend proposal](docs/backend-rewrite-plan.md) contains the original comparison and illustrative traffic budgets.

## Source and maintenance

| Path | Purpose |
| --- | --- |
| `src/installer.lua` | Automatic enrollment, configuration and local installation |
| `src/shared/` | Runtime, HTTPS transport, target watcher and HUD |
| `src/searcher.lua`, `src/killer.lua` | Role controllers |
| `searcher_support.lua`, `killer_support.lua` | Generated standalone role bundles |
| `supabase/migrations/` | Coordination API, durable outcomes and automatic enrollment |
| `tools/publish_loaders.py` | Build and publish the two private owner loaders |
| `tools/install_opiumware.py` | Install and verify the local Mac test autoexecute helper |
| `tools/supabase_admin.py` | Backend deployment and optional manual provisioning |
| `config.example.lua` | Optional manual configuration example |
| `docs/setup.md` | Loader use, administrative setup and recovery |

Edit `src/`, then build and verify:

```sh
npm ci
npm run build
npm test
npm run check
```

Prepare private loaders locally, then publish when ready:

```sh
python3 tools/publish_loaders.py --project-ref wzmtrhfcogpxiekknvjk
python3 tools/publish_loaders.py --project-ref wzmtrhfcogpxiekknvjk --publish
```

Preparing creates `.local/loaders/` and reads project keys through the authenticated Supabase CLI; it does not upload scripts or change the backend. Publishing registers the hashed role enrollment keys, uploads both complete installers to their existing owner URLs, and verifies the uploaded bytes. Editing this checkout alone does not update hosted loaders or an already-running phone.

For Mac Opiumware testing, an operator can run `python3 tools/install_opiumware.py` once to install and verify the local autoexecute dispatcher, then use the same two owner loaders. See [Mac test setup](docs/setup.md#mac-opiumware-test-setup). The Android Delta flow remains a single loader execution.

`npm test` checks backend coordination/enrollment in PGlite and runtime behavior in Lua. Optional PostgreSQL checks exercise actual concurrent database sessions. These checks do not establish a live teleport or kill; recorded live observations are in [validation](docs/validation.md). See [setup](docs/setup.md) for a fresh backend or advanced manual installation.

The unified loader preserves the older role aliases for compatibility, but new installs should use the single Vichop URL and choose the account role in Room & accounts. Use the same room key on Main and Searchers.

## Unified loader

Use this one line on Main and every Searcher:

```lua
loadstring(game:HttpGet("https://wzmtrhfcogpxiekknvjk.supabase.co/storage/v1/object/public/vichop-loaders/43d76005ea3be48ecf7ea54f95604b32f5b02cd8d1f2e017/vichop.lua?v=" .. os.time()))()
```

Choose the role and enter the same room key in `Room & accounts`. Existing role loader URLs remain compatibility aliases.

### Hive approach and connection recovery

Hive claiming tweens directly to the nearest available platform at 90 studs/second by default (`hiveTweenSpeed`, clamped to 25–150). It restores character physics before sending one claim request and waits for ownership. Opening the interface builds only the selected page and yields between controls; other pages are cached after their first selection. Auto rejoin is enabled by default, detects localized connection-error prompts, and retries even if character loading failed. It requires Roblox and the executor to remain responsive.
