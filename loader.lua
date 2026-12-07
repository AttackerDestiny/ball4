-- Ball4 unified loader. Reuses the existing Vichop coordination service.
local endpoint = "https://wzmtrhfcogpxiekknvjk.supabase.co/storage/v1/object/public/vichop-loaders/43d76005ea3be48ecf7ea54f95604b32f5b02cd8d1f2e017/vichop.lua"
local settings
for attempt = 1, 3 do
    local ok, response = pcall(function()
        return game:HttpGet(endpoint .. "?ball4=" .. os.time() .. "-" .. attempt, true)
    end)
    if ok and type(response) == "string" then
        local declaration = response:match("local%s+settings%s*=%s*(%b{})")
        if declaration then
            local parse = loadstring("return " .. declaration, "Ball4/settings")
            if parse then
                local valid, value = pcall(parse)
                if valid and type(value) == "table" and type(value.url) == "string"
                    and type(value.key) == "string" and type(value.setupKeys) == "table"
                    and type(value.setupKeys.killer) == "string" and type(value.setupKeys.searcher) == "string" then
                    settings = declaration
                    break
                end
            end
        end
    end
    if attempt < 3 then task.wait(attempt) end
end
assert(settings, "Ball4 could not download valid Vichop enrollment settings after 3 attempts. Retry the loader.")
local bundle = game:HttpGet("https://raw.githubusercontent.com/AttackerDestiny/ball4/main/unified_support.lua?v=" .. os.time())
local source = "local settings = " .. settings .. '\nsettings.buildId="ball4-59a973b1a7889ed4e9af"\n' .. bundle
getgenv().__VICHOP_UNIFIED_SOURCE = source
return assert(loadstring(source, "Ball4"))()
