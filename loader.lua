-- Ball4 unified loader. Reuses the existing Vichop coordination service.
local upstream = game:HttpGet("https://wzmtrhfcogpxiekknvjk.supabase.co/storage/v1/object/public/vichop-loaders/43d76005ea3be48ecf7ea54f95604b32f5b02cd8d1f2e017/vichop.lua?v=" .. os.time())
local settings = assert(upstream:match("local settings = (%%{[^\n]+%%})"), "Vichop loader settings unavailable")
local bundle = game:HttpGet("https://raw.githubusercontent.com/AttackerDestiny/ball4/main/unified_support.lua?v=" .. os.time())
local source = "local settings = " .. settings .. '\nsettings.buildId="ball4-59a973b1a7889ed4e9af"\n' .. bundle
getgenv().__VICHOP_UNIFIED_SOURCE = source
return assert(loadstring(source, "Ball4"))()
