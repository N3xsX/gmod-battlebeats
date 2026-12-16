local autoPopup = CreateClientConVar("battlebeats_autopopup", "1", true, false, "", 0, 1)
local loadAMsuspense = CreateClientConVar("battlebeats_load_am_suspense", "0", true, false, "", 0, 1)
local startMode = CreateClientConVar("battlebeats_start_mode", "0", true, false, "", 0, 3)
local debugMode = GetConVar("battlebeats_debug_mode")
local enableAmbient = GetConVar("battlebeats_enable_ambient")

local btb = BATTLEBEATS

local ae = {mp3  = true, wav  = true, aiff = true, ogg  = true, flac = true, m4a = true, wma = true}
local function badExt(f)
    btb.print(2, "Loading", "Unsupported file type:", string.GetFileFromFilename(f))
end

local function isAudio(file)
    local ext = string.GetExtensionFromFilename(file)
    return ext and ae[string.lower(ext)] or false
end

local function trackExists(path)
    if not path or path == "" then return false end
    return file.Exists(path, "GAME")
end

local function scan(p, src, out, rel)
    local fs, ds = file.Find(p .. "*", src)
    rel = rel or p
    for _, f in ipairs(fs or {}) do out[#out + 1] = rel .. f end
    for _, d in ipairs(ds or {}) do scan(p .. d .. "/", src, out, rel .. d .. "/") end
end

btb.baseDirs = {"battlebeats", "nombat", "battlemusic", "16thnote", "am_music", "ayykyu_dynmus", "gmmp", "recordplayer"}
btb.dirHandlers = {
    nombat = {
        packType = "nombat",
        handle = function(file)
            if file:match("/a.*%.mp3$") then
                return true, false
            elseif file:match("/c.*%.mp3$") then
                return false, true
            end
        end
    },
    am_music = {
        packType = "amusic",
        handle = function(file)
            if file:find("/background/", 1, true) then
                return true, false
            elseif file:find("/battle/", 1, true)
                or file:find("/battle_intensive/", 1, true) then
                return false, true
            elseif loadAMsuspense:GetBool()
                and file:find("/suspense/", 1, true) then
                return true, true
            end
        end
    },
    ayykyu_dynmus = {
        packType = "dynamo",
        handle = function(file)
            if file:find("/ambient/", 1, true) then
                return true, false
            elseif file:find("/combat/bosses/", 1, true)
                or file:find("/combat/soldiers/", 1, true)
                or file:find("/combat/cops/", 1, true)
                or file:find("/combat/aliens/", 1, true) then
                return false, true
            end
        end
    },
    gmmp = {
        packType = "mp3p",
        handle = function()
            return true, false
        end
    },
    recordplayer = {
        packType = "recordplayer",
        handle = function()
            return true, false
        end
    },
    ["16thnote"] = {
        packType = "16thnote",
        handle = function(file)
            if file:find("/ambient/", 1, true) then
                return true, false
            elseif file:find("/combat/", 1, true) then
                return false, true
            end
        end
    },
    battlemusic = {
        packType = "sbm",
        handle = function(file)
            if file:find("/ambient/", 1, true) then
                return true, false
            elseif file:find("/combat/", 1, true) then
                return false, true
            end
        end
    },
    default = {
        packType = "battlebeats",
        handle = function(file)
            if file:find("/ambient/", 1, true) then
                return true, false
            elseif file:find("/combat/", 1, true) then
                return false, true
            end
        end
    }
}

local loadedWS = {}

--MARK: Finding packs
local function loadSource(name, src, wsid, dbg, root, base, pack)
    local a, c, pt = {}, {}, nil
    root = root or "sound/"

    local function load(d, p)
        local h = btb.dirHandlers[d] or btb.dirHandlers.default
        local fs = {}

        if p then
            scan(root .. d .. "/" .. p .. "/", src, fs, "sound/" .. d .. "/" .. p .. "/")
        else
            local _, packs = file.Find(root .. d .. "/*", src)
            for _, n in ipairs(packs or {}) do
                loadedWS[d .. "/" .. n] = true
                scan(root .. d .. "/" .. n .. "/", src, fs, "sound/" .. d .. "/" .. n .. "/")
            end
        end

        for _, f in ipairs(fs) do
            if not isAudio(f) then
                if dbg then badExt(f) end
                continue
            end

            local aa, cc = h.handle(f)
            if aa then a[#a + 1] = f end
            if cc then c[#c + 1] = f end
            if not pt and (aa or cc) then pt = h.packType end
        end
    end

    if base then
        if not wsid and loadedWS[base .. "/" .. pack] then return end
        load(base, pack)
    else
        for _, d in ipairs(btb.baseDirs) do load(d) end
    end

    if #a == 0 and #c == 0 then return end

    local existingPack = btb.musicPacks[name]
    if existingPack then
        if wsid and existingPack.wsid == wsid then return end
        if wsid then
            name = name .. " [" .. wsid .. "]"
        else
            btb.print(2, "Loading", "Duplicate local pack name skipped:", name)
            return
        end
    end

    btb.print(3, "Loading", "Loaded pack:", name)
    btb.musicPacks[name] = {
        ambient = a,
        combat = c,
        packType = pt,
        source = wsid and "workshop" or "local",
        packContent = #a > 0 and (#c > 0 and "both" or "ambient") or "combat",
        wsid = wsid,
        debug = dbg or nil
    }

    return true
end

local function loadBTB()
    local a, c = {}, {}
    local root = "sound/btb/"
    for _, f in ipairs(file.Find(root .. "*", "GAME") or {}) do
        if isAudio(f) then
            a[#a + 1] = root .. f
        else
            badExt(f)
        end
    end
    for _, f in ipairs(file.Find(root .. "ambient/*", "GAME") or {}) do
        if isAudio(f) then
            a[#a + 1] = root .. "ambient/" .. f
        else
            badExt(f)
        end
    end

    for _, f in ipairs(file.Find(root .. "combat/*", "GAME") or {}) do
        if isAudio(f) then
            c[#c + 1] = root .. "combat/" .. f
        else
            badExt(f)
        end
    end
    if #a == 0 and #c == 0 then return end
    btb.musicPacks["#btb.loading.local_pack"] = {
        ambient = a,
        combat = c,
        packType = "local",
        source = "local",
        packContent = #a > 0 and (#c > 0 and "both" or "ambient") or "combat"
    }
end

local function mainloadPacks(dbg)
    if dbg then btb.musicPacks = {} end
    local t = SysTime()
    local pc = 0

    -- sound/btb
    loadBTB()

    -- mounted addons
    for _, addon in ipairs(engine.GetAddons()) do
        if addon.mounted then
            local ok = loadSource(addon.title, addon.title, addon.wsid)
            if ok then
                pc = pc + 1
            end
        end
    end

    -- local/dedicated server addons
    for _, d in ipairs(btb.baseDirs) do
        local _, packs = file.Find("sound/" .. d .. "/*", "GAME")
        for _, name in ipairs(packs or {}) do
            if not loadedWS[d .. "/" .. name] then
                local ok = loadSource(name, "GAME", nil, dbg, "sound/", d, name)
                if ok then
                    pc = pc + 1
                end
            end
        end
    end

    btb.print(1, "Loading", "Loaded", pc, "packs in", math.Truncate(SysTime() - t, 3), "seconds")
end

local function loadPacks() mainloadPacks(false) end
local function loadPacksDebug() if debugMode:GetBool() then mainloadPacks(true) end end
local function loadtbl(p, tk, tFn, sFn)
    btb[tk] = {}
    if not file.Exists(p, "DATA") then return end
    local fl = util.JSONToTable(file.Read(p, "DATA")) or {}
    for k, v in pairs(fl) do
        if tFn then
            local nk, nv = tFn(k, v)
            if nk ~= nil then
                btb[tk][nk] = nv
            end
        else
            btb[tk][k] = v
        end
    end
    if sFn then sFn() end
end

--MARK: Save functions
function btb.savePackVolumes()
    local valid = {}
    if btb.packVolume then
        for pack, value in pairs(btb.packVolume) do
            if isnumber(value) then
                value = math.Clamp(math.floor(value), 0, 200)
                if value ~= 100 then
                    valid[pack] = value
                end
            end
        end
    end
    local jsonData = util.TableToJSON(valid, true)
    file.Write("battlebeats/battlebeats_pack_volumes.txt", jsonData or "{}")
end

function btb.savePlaylists()
    file.Write("battlebeats/battlebeats_playlists.txt", util.TableToJSON(btb.musicPlaylists or {}, true))
end

function btb.saveTrackData()
    file.Write("battlebeats/track_data.json", util.TableToJSON(btb.trackData or {}, true))
end

--MARK: Loading functions
local function loadPackVolumes()
    loadtbl("battlebeats/battlebeats_pack_volumes.txt", "packVolume",
        function(k, v)
            if not isnumber(v) then return nil end
            v = math.Clamp(math.floor(v), 0, 200)
            if v == 100 then return nil end
            return k, v
        end
    )
end

local function loadPlaylists()
    loadtbl("battlebeats/battlebeats_playlists.txt", "musicPlaylists",
        function(n, d)
            if not isstring(n) or not istable(d) then return nil end
            local nn, nd = btb.validateAndTransformPlaylist(n, d)
            if not nn or not nd then return nil end
            return nn, nd
        end,
        function()
            btb.savePlaylists()
        end
    )
end

local function loadTrackData()
    btb.trackData = {}
    local p = "battlebeats/track_data.json"
    if file.Exists(p, "DATA") then
        btb.trackData = util.JSONToTable(file.Read(p, "DATA")) or {}
    end
end

--MARK: Initialization
local forceCombat = GetConVar("battlebeats_force_combat"):GetBool()
local function _getRandomTrack()
    return btb.GetRandomTrack(btb.currentPacks, forceCombat and true or false)
end

local function getStartingTrack()
    local mode = startMode:GetInt()

    --random
    if forceCombat or mode == 0 then
        return _getRandomTrack()
    end

    -- random favorite
    if mode == 1 then
        local validFavorites = {}
        for trackPath, data in pairs(btb.trackData) do
            if not data.fav then continue end
            if not trackExists(trackPath) then continue end
            local packName = btb.getTrackData(trackPath, true).pack
            local pack = packName and btb.musicPacks[packName]
            if pack and pack.ambient and table.HasValue(pack.ambient, trackPath) then
                validFavorites[#validFavorites + 1] = trackPath
            end
        end
        if #validFavorites == 0 then return _getRandomTrack() end
        return validFavorites[math.random(#validFavorites)]
    end

    -- user selected
    if mode == 2 then
        local selected = cookie.GetString("battlebeats_start_track", "")
        if selected == "" then
            return _getRandomTrack()
        end

        if trackExists(selected) then
            return selected
        else
            return _getRandomTrack()
        end
    end

    -- last track
    if mode == 3 then
        local selected = cookie.GetString("battlebeats_last_track", "")
        if selected == "" then
            return _getRandomTrack()
        end

        if trackExists(selected) then
            return selected
        else
            return _getRandomTrack()
        end
    end
    return _getRandomTrack()
end

local function loadSavedPacks()
    local savedPacks = cookie.GetString("battlebeats_selected_packs", "")
    local override = hook.Run("BattleBeats_PreStartBattleBeats", savedPacks)
    if override == true then return end
    if savedPacks ~= "" then
        btb.currentPacks = util.JSONToTable(savedPacks) or {}
        for packName, _ in pairs(btb.currentPacks) do
            if not btb.musicPacks[packName] then btb.currentPacks[packName] = nil end
        end
        if not table.IsEmpty(btb.currentPacks) then
            btb.print(1, "Startup", "Selected packs:", table.concat(table.GetKeys(btb.currentPacks), ", "))
            local track = getStartingTrack()
            if track and enableAmbient:GetBool() then btb.PlayNextTrack(track) end
        else
            btb.print(2, "Startup", "No saved packs found")
        end
    else
        btb.print(2, "Startup", "No saved packs found")
    end
    if not table.IsEmpty(btb.musicPacks) and table.IsEmpty(btb.currentPacks) and autoPopup:GetBool() then
        RunConsoleCommand("battlebeats_menu")
    end
end

local function trackDataCache()
    for pn, p in pairs(btb.musicPacks) do
        if not p or p.packType == "playlist" then continue end
        for _, t in ipairs(p.ambient or {}) do
            btb.setTrackData(t, "pack", pn, true)
            btb.setTrackData(t, "type", "ambient", true)
        end
        for _, t in ipairs(p.combat or {}) do
            btb.setTrackData(t, "pack", pn, true)
            btb.setTrackData(t, "type", "combat", true)
        end
    end
end

local function findConflicts()
    local conflicts = {
        ["270169947"]  = "Nombat",
        ["3404184965"] = "16th Note",
        ["2911363186"] = "Action Music",
        ["2085721189"] = "Simple Battle Music",
        ["2408876405"] = "DYNAMO",
        ["306423885"]  = "MP3 Radio",
    }

    local function warn(name)
        chat.AddText(
            Color(255, 255, 0), "[BattleBeats] ",
            Color(255, 255, 255), "Warning! ",
            Color(255, 100, 100), name,
            Color(255, 255, 255), " is enabled/mounted. Please disable it to avoid conflicts"
        )
    end

    for _, addon in ipairs(engine.GetAddons()) do
        local name = conflicts[addon.wsid]
        if name and addon.mounted then
            warn(name)
            btb.activeConflicts[name] = true
        end
    end
end

--MARK:Changelog

btb.changelog = btb.changelog or {}

local changelog = btb.changelog
changelog.url = "https://raw.githubusercontent.com/N3xsX/gmod-battlebeats/main/changelog.json"
changelog.pageUrl = "https://github.com/N3xsX/gmod-battlebeats/tree/main"

local seenVersionCvar = CreateClientConVar("battlebeats_seen_version", "", true, false)
local notifiedVersionCvar = CreateClientConVar("battlebeats_notified_version", "", true, false)

local sectionOrder = {"added", "changed", "fixed", "removed"}
local cache = nil
local pendingCallbacks = nil

local function normalizeData(raw)
    if not istable(raw) then return nil end
    local result = {}
    for _, entry in ipairs(raw) do
        if isstring(entry.version) and istable(entry.sections) then
            result[#result + 1] = {
                version = entry.version,
                date = isstring(entry.date) and entry.date or "",
                sections = entry.sections
            }
        end
    end
    return result
end

function changelog.fetch(callback, force)
    if force then cache = nil end

    if cache then
        callback(cache)
        return
    end

    if pendingCallbacks then
        pendingCallbacks[#pendingCallbacks + 1] = callback
        return
    end
    pendingCallbacks = { callback }

    local function finish(data)
        local callbacks = pendingCallbacks
        pendingCallbacks = nil
        cache = data
        for _, cb in ipairs(callbacks) do cb(data) end
    end

    http.Fetch(changelog.url,
        function(body, size, headers, code)
            if code ~= 200 then
                finish(nil)
                return
            end
            finish(normalizeData(util.JSONToTable(body)))
        end,
        function(err)
            btb.print(2, "Loading", "Failed to fetch changelog:", tostring(err))
            finish(nil)
        end
    )
end

function changelog.getSections(entry)
    local result = {}
    for _, key in ipairs(sectionOrder) do
        local notes = entry.sections[key]
        if istable(notes) and #notes > 0 then
            result[#result + 1] = { key = key, notes = notes }
        end
    end
    return result
end

function changelog.hasUnseen()
    return seenVersionCvar:GetString() ~= btb.currentVersion
end

function changelog.markSeen()
    RunConsoleCommand("battlebeats_seen_version", btb.currentVersion)
end

--MARK: Init

SXNOTE = SXNOTE or {}
local old = SXNOTE.RegisterLyrics
function SXNOTE:RegisterLyrics(path, data)
    if old then
        old(self, path, data)
    end
    local songName = string.lower(btb.FormatTrackName(path))
    btb.subtitles[songName] = {
        keyframes = data.keyframes or {}
    }
end

hook.Add("InitPostEntity", "BattleBeats_InitSubtitles", function()
    local files, _ = file.Find("16thnote_lyric/*.lua", "LUA")
    if files and #files > 0 then
        for _, filename in ipairs(files) do
            include("16thnote_lyric/" .. filename)
        end
    end
    btb.InitializeSubtitles()
end)

local function initBattleBeats()
    loadTrackData()
    loadPackVolumes()
    findConflicts()

    loadPacks()
    loadPacksDebug()
    loadPlaylists()
    trackDataCache()
    btb.buildNPCTrackMap()

    loadSavedPacks()
    btb.ValidatePacks()
    btb.initialized = true
    hook.Run("battlebeats_packs_loaded")
end

btb.initialized = false
hook.Add("InitPostEntity", "BattleBeats_StartMusic", function()
    if game.IsDedicated() then btb.print(1, "Init", "BattleBeats is running on dedicated server, all server packs will be loaded as local") end

    local ok, err = pcall(initBattleBeats)
    if not ok then ErrorNoHalt("[BattleBeats] Init failed: " .. tostring(err) .. "\n") end

    timer.Simple(3, function()
        if notifiedVersionCvar:GetString() == btb.currentVersion then return end
        chat.AddText(
            Color(255, 255, 0), "[BattleBeats] ",
            Color(255, 255, 255), "Updated to ",
            Color(100, 255, 100), btb.currentVersion,
            Color(255, 255, 255), "! Click the changelog button in the BattleBeats menu to see what's new"
        )
        RunConsoleCommand("battlebeats_notified_version", btb.currentVersion)
    end)
end)

concommand.Add("battlebeats_reload_packs", function()
    if IsValid(btb.frame) then btb.frame:Close() end
    btb.musicPacks = {}
    btb.checking = false
    loadedWS = {}
    if not btb.initialized then
        pcall(initBattleBeats)
        return
    end
    loadPacks()
    loadPacksDebug()
    loadPlaylists()
    trackDataCache()
    btb.ValidatePacks()
    hook.Run("battlebeats_packs_loaded")
end)

btb.print(1, "Init", "BattleBeats version " .. btb.currentVersion .. "_" .. jit.arch .. " loaded")