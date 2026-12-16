local rootPath = "battlebeats"

local specialFolders = {
    subtitles = true,
    soundscripts = true
}

-- temp
local skipFiles = {
    ["battlebeats/client/cl_spawnmenu_nodegraph.lua"] = true
}

local loadFirst = {
    "battlebeats/sh_battlebeats.lua",
    --"battlebeats/sh_inventory.lua",
    "battlebeats/server/sv_main.lua",
    "battlebeats/server/sv_enforcer.lua",

    "battlebeats/client/cl_main.lua",
    "battlebeats/client/cl_radio.lua",
    "battlebeats/client/bass.lua",
    "battlebeats/client/nodegraph/cl_runtime.lua",

    "battlebeats/client/ui/cl_fonts.lua",
    "battlebeats/client/ui/cl_panel_meta.lua",
    "battlebeats/client/ui/cl_pack_selector_misc.lua"
}

local loadLast = {
    "battlebeats/client/cl_loading.lua"
}

local priorityMap = {}
for i, path in ipairs(loadFirst) do
    priorityMap[path] = i
end

local lastMap = {}
for i, path in ipairs(loadLast) do
    lastMap[path] = i
end

local function collectFiles(path, out)
    local files, dirs = file.Find(path .. "/*", "LUA")
    for _, f in ipairs(files) do
        if string.GetExtensionFromFilename(f) == "lua" then
            out[#out + 1] = path .. "/" .. f
        end
    end
    for _, dir in ipairs(dirs) do
        if not specialFolders[dir] then
            collectFiles(path .. "/" .. dir, out)
        end
    end
end

local function getRealm(filePath)
    local prefix = string.sub(string.GetFileFromFilename(filePath), 1, 3)
    if prefix == "cl_" then return "cl" end
    if prefix == "sv_" then return "sv" end
    if prefix == "sh_" then return "sh" end
    if string.find(filePath, "/client/", 1, true) then return "cl" end
    if string.find(filePath, "/server/", 1, true) then return "sv" end
    return "sh"
end

local function includeFile(filePath)
    local realm = getRealm(filePath)
    if realm == "sv" then
        if SERVER then include(filePath) end
        return
    end
    if SERVER then AddCSLuaFile(filePath) end
    if realm == "sh" or CLIENT then
        include(filePath)
    end
end

local function includeF(path, server)
    local files, dirs = file.Find(path .. "/*", "LUA")
    for _, f in ipairs(files) do
        if string.GetExtensionFromFilename(f) == "lua" then
            if server then
                AddCSLuaFile(path .. "/" .. f)
            else
                include(path .. "/" .. f)
            end
        end
    end
    for _, dir in ipairs(dirs) do
        includeF(path .. "/" .. dir, server)
    end
end

local function includeNF(root, name, server)
    local function scan(p)
        local _, dirs = file.Find(p .. "/*", "LUA")
        for _, d in ipairs(dirs) do
            local x = p .. "/" .. d
            if d == name then
                includeF(x, server)
            else
                scan(x)
            end
        end
    end
    scan(root)
end

if CLIENT then
    file.CreateDir("battlebeats")
    file.CreateDir("battlebeats_graphs")
    file.CreateDir("battlebeats_zones")
    file.CreateDir("battlebeats/subtitles")
    file.CreateDir("battlebeats/subtitles/cache")
end

local allFiles = {}
collectFiles(rootPath, allFiles)
local function getRank(filePath)
    if priorityMap[filePath] then return priorityMap[filePath] end
    if lastMap[filePath] then return 1000000 + lastMap[filePath] end
    return 500000
end

table.sort(allFiles, function(a, b)
    local ra = getRank(a)
    local rb = getRank(b)
    if ra ~= rb then return ra < rb end
    return string.lower(a) < string.lower(b)
end)
for _, filePath in ipairs(allFiles) do
    if not skipFiles[filePath] then
        includeFile(filePath)
    end
end

if SERVER then
    resource.AddWorkshop("3473911205")
    includeNF(rootPath, "subtitles", true)
end

if CLIENT then
    includeNF(rootPath, "subtitles")
    includeNF(rootPath, "soundscripts")
end
