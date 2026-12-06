# Unified one-loader deployment

Use `loaders/vichop.lua` once on Main and every Searcher. It opens the shared Vichop app. In **Room & accounts**, choose Main or Searcher and enter the same room key for the fleet. Main publishes target filters and Searchers report findings. Existing role URLs remain compatibility aliases.

WindUI is vendored at a pinned MIT commit with local icons and no runtime analytics/download. The unified UI includes Windy, Sprouts, Mondo, Combat, Nectar and Performance tabs. Mobile controls use responsive tabs and large tap targets.

The hive claim path uses bounded Humanoid movement without TweenService/root anchoring for Arceus X compatibility. Private credentials, room keys, device identities, and local executor files are excluded.

The latest Arceus X compatibility update caches the unified loader before room setup and uses a bounded Humanoid hive approach without root anchoring or TweenService.

If Searcher stays at **Waiting for shared server pool**, apply the eligible-discovery migration to the existing backend:

```sh
python3 tools/supabase_admin.py deploy --project-ref wzmtrhfcogpxiekknvjk --migration 202612050001_eligible_discovery.sql
```

Discovery now counts destinations eligible for the requesting account, rather than every cached server. A pool filled with five-player servers no longer blocks a room configured below five players. Population exhaustion restarts the ascending server list, and full caches make space for the new page. Existing discovery leases and throttling still apply. This backend update takes effect on the next allocation; loader republishing is unnecessary.
