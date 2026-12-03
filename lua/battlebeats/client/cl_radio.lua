local btb = BATTLEBEATS

local skipAds = CreateClientConVar("battlebeats_radio_skip_ads", "1", true, false, "", 0, 1)
local forceSkipAds = CreateClientConVar("battlebeats_radio_force_skip_ads", "1", true, false, "", 0, 1)
local playlistAutoplay = CreateClientConVar("battlebeats_radio_autoplay", "1", true, false, "", 0, 1)

local adSkipDelay = 7
local loadTimeout = 30
local loadTimeoutMax = 180
local upNextLead = 10
local failStreak = 0

btb.radioLoop = btb.radioLoop or false
btb.radioHistoryVersion = btb.radioHistoryVersion or 0
btb.radioPlaylistVersion = btb.radioPlaylistVersion or 0
btb.radioListTab = btb.radioListTab or "history"

local busyStatuses = {loading = true, ad = true, buffering = true}

local radioClass = {}
radioClass.__index = radioClass
radioClass.isYoutube = true

local radioCounter = 0

local jsBridge = [[
(function () {
    if (window.btbInit) return;
    window.btbInit = true;
    window.btbAllowPause = false;
    window.btbAdStartT = 0;
    var lastTitle = '';
    var adVolume = 0.01;

    var origPush = history.pushState;
    history.pushState = function (state, title, url) {
        var target = String(url || '');
        if (window.btbVideoId && /[?&]v=/.test(target) && target.indexOf(window.btbVideoId) < 0) return;
        return origPush.apply(this, arguments);
    };

    var origPause = HTMLMediaElement.prototype.pause;
    HTMLMediaElement.prototype.pause = function () {
        if (!window.btbAllowPause) return;
        return origPause.apply(this, arguments);
    };

    function pauseVideo(v) {
        window.btbAllowPause = true;
        try { v.pause(); } finally { window.btbAllowPause = false; }
    }

    function playVideo(v) {
        var p = v.play();
        if (p && p.catch) p.catch(function () {});
    }

    function reportPlayability() {
        if (window.btbErrSent) return;

        var response = null;
        try {
            var player = document.getElementById('movie_player');
            if (player && player.getPlayerResponse) response = player.getPlayerResponse();
        } catch (e) {}
        if (!response) response = window.ytInitialPlayerResponse;

        if (response && response.videoDetails && response.videoDetails.isLive === true) {
            window.btbErrSent = true;
            console.log('BTB_ERR|LIVE_STREAM|0|Live streams are not supported');
            return;
        }

        var ps = response && response.playabilityStatus;
        if (!ps || !ps.status || ps.status === 'OK') return;

        var reason = ps.reason || '';
        var renderer = ps.errorScreen && ps.errorScreen.playerErrorMessageRenderer;
        if (!reason && renderer && renderer.reason) reason = renderer.reason.simpleText || '';

        window.btbErrSent = true;
        console.log('BTB_ERR|' + ps.status + '|' + (ps.desktopLegacyAgeGateReason ? 1 : 0) + '|' + String(reason).replace(/\|/g, '/'));
    }

    function bufferedAhead(v) {
        if (!v.buffered || !v.buffered.length) return 0;
        for (var i = 0; i < v.buffered.length; i++) {
            if (v.currentTime >= v.buffered.start(i) && v.currentTime <= v.buffered.end(i)) {
                return v.buffered.end(i) - v.currentTime;
            }
        }
        return 0;
    }

    function parseDuration(text) {
        var parts = String(text || '').split(':');
        var seconds = 0;
        for (var i = 0; i < parts.length; i++) seconds = seconds * 60 + (parseInt(parts[i], 10) || 0);
        return seconds;
    }

    function textOf(node) {
        if (!node) return '';
        if (node.simpleText) return node.simpleText;
        if (node.runs) return node.runs.map(function (r) { return r.text; }).join('');
        return '';
    }

    function reportPlaylist() {
        if (window.btbPlaylistSent || !window.btbPlaylistId) return;

        var data = window.ytInitialData;
        var watch = data && data.contents && data.contents.twoColumnWatchNextResults;
        var playlist = watch && watch.playlist && watch.playlist.playlist;
        if (!playlist || !playlist.contents) return;

        window.btbPlaylistSent = true;

        var count = 0;
        console.log('BTB_PLH|' + String(playlist.title || '').replace(/[\r\n]+/g, ' '));
        for (var i = 0; i < playlist.contents.length; i++) {
            var item = playlist.contents[i].playlistPanelVideoRenderer;
            if (!item || !item.videoId || item.unplayableText) continue;
            count++;
            console.log('BTB_PLI|' + item.videoId + '|' + parseDuration(textOf(item.lengthText)) + '|' + textOf(item.title).replace(/[\r\n]+/g, ' '));
        }
        console.log('BTB_PLE|' + count);
    }

    setInterval(function () {
        reportPlayability();
        reportPlaylist();

        var v = document.querySelector('video');
        if (!v) return;

        var box = document.querySelector('.html5-video-player');
        var isAd = (box && box.classList.contains('ad-showing')) ? 1 : 0;

        var wantVol = (typeof window.btbVolume === 'number') ? window.btbVolume : null;
        if (isAd) wantVol = (wantVol === null) ? adVolume : Math.min(wantVol, adVolume);
        if (wantVol !== null && Math.abs(v.volume - wantVol) > 0.0005) v.volume = wantVol;

        var title = document.title.replace(/^\(\d+\)\s*/, '').replace(/\s*-\s*YouTube$/, '');
        if (title && title !== 'YouTube' && title !== lastTitle) {
            lastTitle = title;
            console.log('BTB_TITLE|' + title);
        }

        if (isAd) {
            if (!window.btbAdStartT) window.btbAdStartT = Date.now();
            var adElapsed = (Date.now() - window.btbAdStartT) / 1000;

            if (window.btbAdSkip && adElapsed >= window.btbAdSeekDelay && v.duration && isFinite(v.duration) && v.currentTime < v.duration - 0.5) {
                v.currentTime = Math.max(0, v.duration - 0.2);
            }

            if (v.paused && !v.ended) playVideo(v);
        } else {
            window.btbAdStartT = 0;

            if (window.btbPaused) {
                if (!v.paused) pauseVideo(v);
            } else if (v.paused && !v.ended) {
                playVideo(v);
            }
        }

        if (v.muted) v.muted = false;

        v.loop = !isAd && !!window.btbLoop;

        var autonav = document.querySelector('.ytp-autonav-toggle-button');
        if (autonav && autonav.getAttribute('aria-checked') === 'true') autonav.click();

        console.log('BTB_YT|' + (v.currentTime || 0) + '|' + (v.duration || 0) + '|' + (v.paused ? 1 : 0) + '|' + (v.ended ? 1 : 0) + '|' + isAd + '|' + v.readyState + '|' + bufferedAhead(v).toFixed(1));
    }, 250);
})();
]]

--MARK:Helpers

local function getRadio()
    local station = btb.currentPreviewStation
    if IsValid(station) and station.isYoutube then return station end
end
btb.getRadio = getRadio

local function showsPreviewNotification()
    local cvar = GetConVar("battlebeats_show_preview_notification")
    return cvar == nil or cvar:GetBool()
end

local function resumeMainMusic()
    if IsValid(btb.currentPreviewStation) then return end
    if table.IsEmpty(btb.currentPacks or {}) then return end
    local track = btb.GetRandomTrack(btb.currentPacks, btb.isInCombat)
    if track then btb.PlayNextTrack(track) end
end

local function syncNotification(radio)
    if btb.currentPreviewStation ~= radio or not btb.updateNotification then return end
    btb.updateNotification({
        trackName = radio.title ~= "" and radio.title or nil,
        packName = "YouTube",
        status = busyStatuses[radio.status] and radio.status or false,
        statusText = radio:getStatusText(),
    })
end

local function pushSettings(radio)
    radio:run("window.btbAdSkip = " .. (skipAds:GetBool() and "1" or "0") .. "; window.btbAdSeekDelay = " .. (forceSkipAds:GetBool() and "0" or tostring(adSkipDelay)) ..
        "; window.btbLoop = " .. (btb.radioLoop and "1" or "0") .. "; window.btbVideoId = '" .. radio.videoId .. "'; window.btbPlaylistId = '" .. (radio.playlistId or "") .. "';")
end

--MARK:History

local historyFile = "battlebeats/radio_history.json"
local function loadHistory()
    local json = file.Read(historyFile, "DATA")
    local data = json and util.JSONToTable(json)
    btb.radioHistory = istable(data) and data or {}
end

local function saveHistory()
    file.Write(historyFile, util.TableToJSON(btb.radioHistory or {}))
    btb.radioHistoryVersion = btb.radioHistoryVersion + 1
end

function btb.getRadioHistory()
    if not btb.radioHistory then loadHistory() end
    return btb.radioHistory
end

local function addToHistory(videoId, playlistId)
    local history = btb.getRadioHistory()
    local title = ""

    for i, entry in ipairs(history) do
        if entry.id == videoId then
            title = entry.title or ""
            table.remove(history, i)
            break
        end
    end

    table.insert(history, 1, { id = videoId, title = title, time = os.time(), list = playlistId })

    while #history > 50 do
        table.remove(history)
    end

    saveHistory()
end

local function setHistoryTitle(videoId, title)
    for _, entry in ipairs(btb.getRadioHistory()) do
        if entry.id == videoId then
            if entry.title ~= title then
                entry.title = title
                saveHistory()
            end
            return
        end
    end
end

function btb.removeRadioHistory(videoId)
    local history = btb.getRadioHistory()

    for i, entry in ipairs(history) do
        if entry.id == videoId then
            table.remove(history, i)
            saveHistory()
            return
        end
    end
end

function btb.clearRadioHistory()
    btb.radioHistory = {}
    saveHistory()
end

--MARK:Link parsing

local function cleanLinkInput(input)
    if not isstring(input) then return nil end
    input = string.Trim(input)
    input = string.gsub(input, "^[\"']+", "")
    input = string.gsub(input, "[\"']+$", "")
    return input
end

function btb.extractYoutubeId(input)
    input = cleanLinkInput(input)
    if not input then return nil end

    if #input == 11 and not string.find(input, "[^%w_%-]") then return input end

    if not string.find(input, "youtu", 1, true) then return nil end
    local id = string.match(input, "[?&]v=([%w_%-]+)") or string.match(input, "youtu%.be/([%w_%-]+)") or string.match(input, "/shorts/([%w_%-]+)") or string.match(input, "/embed/([%w_%-]+)") or string.match(input, "/live/([%w_%-]+)")

    if id and #id == 11 then return id end
end

function btb.extractYoutubePlaylistId(input)
    input = cleanLinkInput(input)
    if not input or not string.find(input, "youtu", 1, true) then return nil end
    local id = string.match(input, "[?&]list=([%w_%-]+)")
    if not id or #id < 12 then return nil end -- too short = special lists (WL, LL)
    if string.find(id, "^RD") then return nil end -- mixes are endless and different for every video
    return id
end

--MARK:Playlist

local playlistFile = "battlebeats/radio_playlist.json"
function btb.getRadioPlaylist()
    if btb.radioPlaylist == nil then
        local json = file.Read(playlistFile, "DATA")
        local data = json and util.JSONToTable(json)
        local valid = istable(data) and isstring(data.id) and istable(data.items)
        btb.radioPlaylist = valid and data or false
    end
    return btb.radioPlaylist or nil
end

local function savePlaylist()
    file.Write(playlistFile, util.TableToJSON(btb.radioPlaylist))
    btb.radioPlaylistVersion = btb.radioPlaylistVersion + 1
end

function btb.clearRadioPlaylist()
    btb.radioPlaylist = false
    file.Delete(playlistFile)
    btb.radioPlaylistVersion = btb.radioPlaylistVersion + 1
end

local function getPlaylistIndex(radio)
    local playlist = btb.getRadioPlaylist()
    if not playlist or not radio.playlistId or playlist.id ~= radio.playlistId then return nil end
    local cached = radio.playlistIndex
    if cached and playlist.items[cached] and playlist.items[cached].id == radio.videoId then return cached end
    for i, item in ipairs(playlist.items) do
        if item.id == radio.videoId then
            radio.playlistIndex = i
            return i
        end
    end
end

local function getNextPlaylistItem(radio)
    if not radio.playlistId or btb.radioLoop or not playlistAutoplay:GetBool() then return nil end
    local index = getPlaylistIndex(radio)
    if not index then return nil end
    local playlist = btb.getRadioPlaylist()
    return playlist.items[index + 1], index + 1
end

local function hideUpNext(radio)
    radio.upNextShown = false
    if btb.hideUpNextNotification then btb.hideUpNextNotification() end
end

local function commitPlaylist(radio)
    local buffer = radio.playlistBuffer
    radio.playlistBuffer = nil
    if not buffer or #buffer.items == 0 or not radio.playlistId then return end

    local previous = btb.getRadioPlaylist()
    local isNew = not previous or previous.id ~= radio.playlistId

    btb.radioPlaylist = { id = radio.playlistId, title = buffer.title, items = buffer.items }
    savePlaylist()

    if isNew then btb.radioListTab = "playlist" end
    hook.Run("BattleBeats_RadioPlaylist", radio, btb.radioPlaylist)
end

local function checkUpNext(radio)
    if not radio.ready or radio.ended then return end

    local remaining = radio.knownDuration - radio.time

    if radio.upNextShown then
        if remaining > upNextLead + 2 then hideUpNext(radio) end
        return
    end

    if remaining > upNextLead or remaining <= 0.5 or radio.knownDuration <= upNextLead * 2 then return end
    if not showsPreviewNotification() or not btb.showUpNextNotification then return end

    local item = getNextPlaylistItem(radio)
    if not item then return end

    radio.upNextShown = true
    local playlist = btb.getRadioPlaylist()
    btb.showUpNextNotification(item.title ~= "" and item.title or "YouTube", playlist.title, upNextLead)
    hook.Run("BattleBeats_RadioUpnext", radio, item)
end

local function playNextInPlaylist(radio)
    local item, index = getNextPlaylistItem(radio)
    if not item then return false end
    local playlist = btb.getRadioPlaylist()
    radio:Stop()
    return btb.playRadio(item.id, { playlistId = playlist.id, playlistIndex = index, auto = true })
end

--MARK:Channel interface

function radioClass:IsValid() return not self.dead end
function radioClass:GetFileName() return self.fileName end
function radioClass:GetTime() return self.time end
function radioClass:GetLength() return self.duration end
function radioClass:GetVolume() return self.requestedVolume end

function radioClass:GetState()
    if self.dead then return GMOD_CHANNEL_STOPPED end
    local status = self.status
    if status == "playing" then return GMOD_CHANNEL_PLAYING end
    if status == "paused" then return GMOD_CHANNEL_PAUSED end
    if busyStatuses[status] then return GMOD_CHANNEL_STALLED end
    return GMOD_CHANNEL_STOPPED
end

function radioClass:FFT() return false end

function radioClass:SetVolume(volume)
    self.requestedVolume = math.Clamp(volume or 0, 0, 10)
    self.volume = math.Clamp(self.requestedVolume * 0.5, 0, 1)
    local changed = self.volume ~= self.pushedVolume
    if changed and (math.abs(self.volume - self.pushedVolume) >= 0.02 or self.volume <= 0 or self.volume >= 1) then
        self:pushVolume()
    end
end

function radioClass:SetTime(seconds)
    if not self:canSeek() then return end
    seconds = math.max(0, seconds or 0)
    if self.duration > 0 then seconds = math.min(seconds, self.duration - 0.5) end
    self.time = seconds
    self:run("var v = document.querySelector('video'); if (v) v.currentTime = " .. string.format("%.2f", seconds) .. ";")
end

function radioClass:Play()
    self.paused = false
    self:run("window.btbPaused = false;")
    if self.status == "paused" then self:setStatus("playing") end
end

function radioClass:Pause()
    self.paused = true
    self:run("window.btbPaused = true;")
    if self.status == "playing" or self.status == "buffering" then self:setStatus("paused") end
end

function radioClass:Stop()
    if self.dead then return end
    self.dead = true
    timer.Remove(self.timerName)
    if self.upNextShown then hideUpNext(self) end
    if IsValid(self.html) then self.html:Remove() end
    if self.status ~= "failed" and self.status ~= "ended" then self.status = "stopped" end
end

--MARK:Extra interface

function radioClass:run(js)
    if IsValid(self.html) then self.html:RunJavascript(js) end
end

function radioClass:pushVolume()
    self.pushedVolume = self.volume
    self:run("window.btbVolume = " .. self.volume .. ";")
end

function radioClass:setStatus(newStatus)
    if self.status == newStatus then return end
    local oldStatus = self.status
    self.status = newStatus
    syncNotification(self)
    hook.Run("BattleBeats_RadioStatus", self, newStatus, oldStatus)
end

function radioClass:restart()
    self.time = 0
    self:run("var v = document.querySelector('video'); if (v) { v.currentTime = 0; var p = v.play(); if (p && p.catch) p.catch(function () {}); }")
end

function radioClass:seekBy(delta)
    self:SetTime(self.time + delta)
end

function radioClass:getStatus() return self.status end
function radioClass:getTitle() return self.title end
function radioClass:getVideoId() return self.videoId end
function radioClass:getPlaylistId() return self.playlistId end
function radioClass:getPlaylistIndex() return getPlaylistIndex(self) end
function radioClass:isReady() return self.ready end
function radioClass:getBufferedAhead() return self.bufferedAhead end
function radioClass:getAdCount() return self.adCount end
function radioClass:isPaused() return self.paused end
function radioClass:isBusy() return busyStatuses[self.status] == true end

function radioClass:getProgress()
    if self.duration <= 0 then return 0 end
    return math.Clamp(self.time / self.duration, 0, 1)
end

function radioClass:canSeek()
    return self.status == "playing" or self.status == "paused" or self.status == "buffering"
end

function radioClass:getStatusText()
    local status = self.status
    if status == "loading" then return "Loading..." end
    if status == "ad" then return skipAds:GetBool() and "Skipping ad..." or "Ad playing..." end
    if status == "buffering" then return "Buffering..." end
    if status == "paused" then return "Paused" end
    return nil
end

--MARK:Page messages

local ageStatuses = {
    AGE_CHECK_REQUIRED = true,
    AGE_VERIFICATION_REQUIRED = true,
    CONTENT_CHECK_REQUIRED = true,
}

local function isAgeRestricted(status, ageGate, reason)
    if ageStatuses[status] or ageGate == "1" then return true end
    local lowered = string.lower(reason or "")
    return string.find(lowered, "%f[%a]age%f[%A]") ~= nil or string.find(lowered, "inappropriate", 1, true) ~= nil
end

local function failRadio(radio, reason, detail)
    if radio.dead then return end

    local wasCurrent = getRadio() == radio

    radio.failReason = reason
    radio:setStatus("failed")
    radio:Stop()

    hook.Run("BattleBeats_RadioFailed", radio, reason, detail)
    btb.print(2, "Radio", string.format("Radio failed: %s (%s)", reason, tostring(detail)))

    if not wasCurrent then return end

    if reason == "age" then
        notification.AddLegacy("This video is age restricted and can't be played here", NOTIFY_ERROR, 6)
    elseif reason == "live" then
        notification.AddLegacy("Live streams are not supported", NOTIFY_ERROR, 6)
    elseif reason == "unavailable" then
        local suffix = (detail and detail ~= "") and (": " .. detail) or ""
        notification.AddLegacy("This video can't be played" .. suffix, NOTIFY_ERROR, 6)
    else
        notification.AddLegacy("#btb.main.soundfail", NOTIFY_ERROR, 4)
    end

    if reason ~= "timeout" then btb.removeRadioHistory(radio.videoId) end

    if reason ~= "timeout" and radio.playlistId then
        failStreak = failStreak + 1
        if failStreak <= 3 and playNextInPlaylist(radio) then return end
    end

    btb.HideNotification()
    btb.currentPreviewTrack = nil
    resumeMainMusic()
end

local function finishPlayback(radio)
    if radio.ended then return end
    radio.ended = true
    radio:setStatus("ended")
    hook.Run("BattleBeats_RadioEnded", radio)
    timer.Simple(0, function()
        if getRadio() ~= radio then return end
        if playNextInPlaylist(radio) then return end
        btb.stopRadio(true)
    end)
end

local function handleMessage(radio, msg)
    if radio.dead or not isstring(msg) then return end

    local title = string.match(msg, "^BTB_TITLE|(.+)$")
    if title then
        radio.title = string.sub(title, 1, 200)
        setHistoryTitle(radio.videoId, radio.title)
        syncNotification(radio)
        hook.Run("BattleBeats_RadioTitle", radio, radio.title)
        return
    end

    local playlistTitle = string.match(msg, "^BTB_PLH|(.*)$")
    if playlistTitle then
        radio.playlistBuffer = { title = string.sub(playlistTitle, 1, 150), items = {} }
        return
    end

    local itemId, itemDuration, itemTitle = string.match(msg, "^BTB_PLI|([%w_%-]+)|(%d*)|(.*)$")
    if itemId then
        local buffer = radio.playlistBuffer
        if buffer and #buffer.items < 500 then
            buffer.items[#buffer.items + 1] = { id = itemId, duration = tonumber(itemDuration) or 0, title = string.sub(itemTitle, 1, 200) }
        end
        return
    end

    if string.find(msg, "^BTB_PLE|") then
        commitPlaylist(radio)
        return
    end

    local errStatus, errAge, errReason = string.match(msg, "^BTB_ERR|([^|]*)|([^|]*)|(.*)$")
    if errStatus then
        local reason = errStatus == "LIVE_STREAM" and "live" or (isAgeRestricted(errStatus, errAge, errReason) and "age" or "unavailable")
        failRadio(radio, reason, errReason)
        return
    end

    local timeStr, durStr, pausedStr, endedStr, adStr, readyStr, bufStr = string.match(msg, "^BTB_YT|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if not timeStr then return end

    if math.abs(radio.volume - radio.pushedVolume) > 0.001 then radio:pushVolume() end
    if adStr == "1" then
        radio.lastAdT = RealTime()
        if radio.status ~= "ad" then radio.adCount = radio.adCount + 1 end
        radio:setStatus("ad")
        return
    end

    local duration = tonumber(durStr) or 0
    if duration ~= duration or duration == math.huge then duration = 0 end

    local prevTime = radio.time
    radio.time = tonumber(timeStr) or 0
    radio.bufferedAhead = tonumber(bufStr) or 0
    radio.lastReadyState = tonumber(readyStr) or 0
    radio.lastEnded = endedStr

    if radio.ready then
        local known = radio.knownDuration
        local wasNearEnd = known > 10 and prevTime >= known - 3
        local mediaChanged = duration == 0 or math.abs(duration - known) > 2
        if mediaChanged and wasNearEnd then
            finishPlayback(radio)
            return
        end
    end

    if duration > 0 and not (radio.ready and math.abs(duration - radio.knownDuration) > 2) then
        radio.duration = duration
    end

    if not radio.ready and duration > 0 then
        radio.ready = true
        radio.knownDuration = duration
        failStreak = 0
        timer.Remove(radio.timerName)
    end

    checkUpNext(radio)

    if radio.ready and not radio.ended then
        local known = radio.knownDuration
        local reachedEnd = endedStr == "1" and known > 10 and radio.time >= known - 1.5
        local nearEnd = known > 10 and radio.time >= known - 0.5 and pausedStr ~= "1" and not radio.paused
        if reachedEnd or (nearEnd and not btb.radioLoop) then
            if btb.radioLoop then
                if RealTime() - radio.restartedAt > 1 then
                    radio.restartedAt = RealTime()
                    radio:restart()
                end
                return
            end
            finishPlayback(radio)
            return
        end
    end

    if radio.ended then return end

    local lowBuffer = (tonumber(readyStr) or 0) < 3 and pausedStr ~= "1"
    if lowBuffer then
        radio.lowBufferSince = radio.lowBufferSince or RealTime()
    else
        radio.lowBufferSince = nil
    end

    if not radio.ready then
        radio:setStatus("loading")
    elseif radio.paused then
        radio:setStatus("paused")
    elseif lowBuffer then
        if RealTime() - radio.lowBufferSince > 0.6 then radio:setStatus("buffering") end
    else
        radio:setStatus("playing")
    end
end

--MARK:Creation

local function createRadio(videoId, playlistId, playlistIndex)
    radioCounter = radioCounter + 1

    if playlistId and not string.match(playlistId, "^[%w_%-]+$") then playlistId = nil end

    local radio = setmetatable({
        videoId = videoId,
        playlistId = playlistId,
        playlistIndex = playlistIndex,
        upNextShown = false,
        fileName = "https://www.youtube.com/watch?v=" .. videoId,
        status = "loading",
        title = "",
        time = 0,
        duration = 0,
        knownDuration = 0,
        bufferedAhead = 0,
        lastReadyState = 0,
        lastEnded = "0",
        restartedAt = -math.huge,
        volume = 0,
        requestedVolume = 0,
        pushedVolume = -1,
        paused = false,
        ended = false,
        ready = false,
        adCount = 0,
        lastAdT = -math.huge,
        lowBufferSince = nil,
        startedAt = RealTime(),
        timerName = "battlebeats_radio_timeout_" .. radioCounter,
    }, radioClass)

    local html = vgui.Create("DHTML")
    html:SetSize(1280, 720)
    html:SetPos(0, 0)
    html:SetMouseInputEnabled(false)
    html:SetKeyboardInputEnabled(false)
    html:SetPaintedManually(true)
    radio.html = html
    html.ConsoleMessage = function(self, msg)
        handleMessage(radio, msg)
    end

    local function inject(self)
        if radio.dead then return end
        self:RunJavascript("window.btbPaused = " .. tostring(radio.paused) .. ";")
        pushSettings(radio)
        radio:pushVolume()
        self:RunJavascript(jsBridge)
    end

    html.OnBeginLoadingDocument = inject
    html.OnDocumentReady = inject
    html:OpenURL(radio.fileName .. (radio.playlistId and ("&list=" .. radio.playlistId) or "") .. "&hl=en")

    timer.Create(radio.timerName, 2, 0, function()
        if radio.dead or radio.ready then
            timer.Remove(radio.timerName)
            return
        end
        local elapsed = RealTime() - radio.startedAt
        local adActive = RealTime() - radio.lastAdT < 2
        if (elapsed > loadTimeout and not adActive) or elapsed > loadTimeoutMax then
            failRadio(radio, "timeout")
        end
    end)

    return radio
end

function btb.playRadio(input, opts)
    local videoId = btb.extractYoutubeId(input)
    if not videoId then return false end

    opts = istable(opts) and opts or {}
    local playlistId = opts.playlistId or btb.extractYoutubePlaylistId(input)
    if not opts.auto then failStreak = 0 end

    if btb.hideUpNextNotification then btb.hideUpNextNotification() end

    if btb.cancelPendingPreview then btb.cancelPendingPreview() end
    timer.Remove("BattleBeats_NextPreviewTrack")

    if IsValid(btb.currentStation) then btb.FadeMusic(btb.currentStation, false) end
    timer.Remove("BattleBeats_NextTrack")
    timer.Remove("BattleBeats_CheckSound")

    if IsValid(btb.currentPreviewStation) then btb.FadeMusic(btb.currentPreviewStation, false) end

    local radio = createRadio(videoId, playlistId, opts.playlistIndex)
    btb.currentPreviewStation = radio
    btb.currentPreviewTrack = radio:GetFileName()
    radio:SetVolume(btb.adjustVolume(radio:GetFileName(), nil, true))
    if not opts.auto then addToHistory(videoId, radio.playlistId) end

    if showsPreviewNotification() then btb.ShowTrackNotification(radio:GetFileName(), false, true) end

    return true
end

function btb.stopRadio(resume)
    local radio = getRadio()
    if not radio then return end
    radio:Stop()
    btb.HideNotification()
    btb.currentPreviewTrack = nil
    if resume ~= false then resumeMainMusic() end
end

function btb.toggleRadioPause()
    local radio = getRadio()
    if not radio then return end

    if radio:isPaused() then
        radio:Play()
        if showsPreviewNotification() then btb.ShowTrackNotification(radio:GetFileName(), false, true) end
    else
        radio:Pause()
        if showsPreviewNotification() then btb.HideNotification() end
    end
end

function btb.isRadioLoop()
    return btb.radioLoop
end

function btb.setRadioLoop(state)
    btb.radioLoop = state and true or false
    local radio = getRadio()
    if not radio then return end
    pushSettings(radio)
    if btb.radioLoop and radio.upNextShown then hideUpNext(radio) end
end

--MARK:Settings and commands

local function onAdSettingChanged()
    local radio = getRadio()
    if not radio then return end
    pushSettings(radio)
    syncNotification(radio)
end

cvars.AddChangeCallback("battlebeats_radio_skip_ads", onAdSettingChanged, "battlebeats_radio_skip_ads_sync")
cvars.AddChangeCallback("battlebeats_radio_force_skip_ads", onAdSettingChanged, "battlebeats_radio_force_skip_ads_sync")

cvars.AddChangeCallback("battlebeats_radio_autoplay", function(_, _, new)
    local radio = getRadio()
    if radio and new == "0" and radio.upNextShown then hideUpNext(radio) end
end, "battlebeats_radio_autoplay_sync")

concommand.Add("battlebeats_radio_play", function(ply, cmd, args, argStr)
    if not btb.playRadio(argStr) then
        btb.print(2, "Radio", "Invalid YouTube link, got: '", tostring(argStr), "' (wrap links in quotes)")
    end
end)

concommand.Add("battlebeats_radio_stop", function()
    btb.stopRadio(true)
end)

hook.Add("BattleBeats_RadioStatus", "battlebeats_radio_debug", function(radio, newStatus, oldStatus)
    btb.print(3, "Radio", string.format("Status: %s -> %s (t=%.1f/%.1f ready=%d ended=%s)", tostring(oldStatus), newStatus, radio.time, radio.knownDuration, radio.lastReadyState, radio.lastEnded))
end)
