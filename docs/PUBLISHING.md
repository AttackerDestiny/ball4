# Unified one-loader deployment

Use `loaders/vichop.lua` once on Main and every Searcher. It opens the shared Vichop app. In **Room & accounts**, choose Main or Searcher and enter the same room key for the fleet. Main publishes target filters and Searchers report findings. Existing role URLs remain compatibility aliases.

WindUI is vendored at a pinned MIT commit with local icons and no runtime analytics/download. The unified UI includes Windy, Sprouts, Mondo, Combat, Nectar and Performance tabs. Mobile controls use responsive tabs and large tap targets.

The hive claim path uses a direct, bounded tween to the platform, restores character physics, then verifies one claim request. Private credentials, room keys, device identities, and local executor files are excluded.

The unified loader is cached before room setup. UI pages build on first selection with frame yields between controls. Auto rejoin polls the native error prompt as well as error events, including localized Error 2 prompts and failures before character loading; disable it from Performance if needed. A frozen or terminated Roblox process still requires restarting externally. These changes passed focused Lua behavior and Luau compilation checks; no live Roblox client was connected for this update. Republish the loader URLs and execute the loader again to install the client changes.

If Searcher stays at **Waiting for shared server pool**, apply the eligible-discovery migration to the existing backend:

```sh
python3 tools/supabase_admin.py deploy --project-ref wzmtrhfcogpxiekknvjk --migration 202612050001_eligible_discovery.sql
```

Discovery now counts destinations eligible for the requesting account, rather than every cached server. A pool filled with five-player servers no longer blocks a room configured below five players. Population exhaustion restarts the ascending server list, and full caches make space for the new page. Existing discovery leases and throttling still apply. This backend update takes effect on the next allocation; loader republishing is unnecessary.

If allocation repeatedly returns the previous server while the UI says the pool is empty, apply the follow-up migration:

```sh
python3 tools/supabase_admin.py deploy --project-ref wzmtrhfcogpxiekknvjk --migration 202612060001_previous_destination.sql
```

Prepared reservations now obey the previous-server exclusion used for fresh candidates. An unused previous reservation is retired so allocation can choose another destination. The updated Searcher also explicitly rejects a repeated assignment and displays a recovery status. Existing departure handoffs and reservations belonging to other accounts are preserved.
