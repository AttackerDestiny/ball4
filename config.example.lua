-- Optional manual configuration only.
-- Normal setup: execute the private line from .local/loaders/searcher_loadstring.lua
-- or .local/loaders/killer_loadstring.lua; it creates configuration automatically.
-- For this manual path, use a different revocable device token for every phone.
getgenv().VICHOP_CONFIG = {
    url = "https://YOUR_PROJECT.supabase.co",
    key = "YOUR_SUPABASE_PUBLISHABLE_KEY",
    token = "THIS_CLOUDPHONES_PRIVATE_DEVICE_TOKEN",
    role = "searcher", -- use "killer" with the killer script and token
    killMode = "fly", -- killer: "fly" or "walk"; change in SETTINGS
    lowQuality = true, -- visual-only AFK preset; restores on stop
    fpsLimit = 30,
    autoRejoin = true,
    hiveTweenSpeed = 90, -- studs per second; clamped to 25..150
    nectarSaving = {
        enabled = false, -- enable after choosing a planter you want managed
        nectar = "Comforting",
        planter = "Paper",
        field = "Dandelion Field",
        harvest = "either", -- "time" (2h), "full" (100%), or "either"
    },
    scanSeconds = 1.0,
    minimumHopSeconds = 4, -- searcher arrival settling interval; clamped to 4..30
    pollSeconds = 1,
    queueOnTeleport = true,
}

-- Load the generated searcher_support.lua or killer_support.lua after this.
-- Never put a Supabase service-role key or account access token here.
