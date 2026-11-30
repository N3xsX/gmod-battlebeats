local btb = BATTLEBEATS

local skipAds = CreateClientConVar("battlebeats_radio_skip_ads", "1", true, false, "", 0, 1)
local forceSkipAds = CreateClientConVar("battlebeats_radio_force_skip_ads", "1", true, false, "", 0, 1)

local adSkipDelay = 7
local loadTimeout = 30
local loadTimeoutMax = 180

btb.radioLoop = btb.radioLoop or false
btb.radioHistoryVersion = btb.radioHistoryVersion or 0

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
    var adVolume = 0.01; // volume used while an ad is showing (1%)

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

    setInterval(function () {
        reportPlayability();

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
        "; window.btbLoop = " .. (btb.radioLoop and "1" or "0") .. "; window.btbVideoId = '" .. radio.videoId .. "';")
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

local function addToHistory(videoId)
    local history = btb.getRadioHistory()
    local title = ""

    for i, entry in ipairs(history) do
        if entry.id == videoId then
            title = entry.title or ""
            table.remove(history, i)
            break
        end
    end

    table.insert(history, 1, { id = videoId, title = title, time = os.time() })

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

function btb.extractYoutubeId(input)
    if not isstring(input) then return nil end

    input = string.Trim(input)
    input = string.gsub(input, "^[\"']+", "")
    input = string.gsub(input, "[\"']+$", "")

    if #input == 11 and not string.find(input, "[^%w_%-]") then return input end

    if not string.find(input, "youtu", 1, true) then return nil end
    local id = string.match(input, "[?&]v=([%w_%-]+)") or string.match(input, "youtu%.be/([%w_%-]+)") or string.match(input, "/shorts/([%w_%-]+)") or string.match(input, "/embed/([%w_%-]+)") or string.match(input, "/live/([%w_%-]+)")

    if id and #id == 11 then return id end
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

    btb.HideNotification()
    btb.currentPreviewTrack = nil
    resumeMainMusic()
end

local function finishPlayback(radio)
    if radio.ended then return end
    radio.ended = true
    radio:setStatus("ended")
    hook.Run("battlebeats_radio_ended", radio)
    timer.Simple(0, function()
        if getRadio() == radio then btb.stopRadio(true) end
    end)
end

local function handleMessage(radio, msg)
    if radio.dead or not isstring(msg) then return end

    local title = string.match(msg, "^BTB_TITLE|(.+)$")
    if title then
        radio.title = string.sub(title, 1, 200)
        setHistoryTitle(radio.videoId, radio.title)
        syncNotification(radio)
        hook.Run("battlebeats_radio_title", radio, radio.title)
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
        timer.Remove(radio.timerName)
    end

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

local function createRadio(videoId)
    radioCounter = radioCounter + 1

    local radio = setmetatable({
        videoId = videoId,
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
    html:OpenURL(radio.fileName .. "&hl=en")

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

function btb.playRadio(input)
    local videoId = btb.extractYoutubeId(input)
    if not videoId then return false end

    if btb.cancelPendingPreview then btb.cancelPendingPreview() end
    timer.Remove("BattleBeats_NextPreviewTrack")

    if IsValid(btb.currentStation) then btb.FadeMusic(btb.currentStation, false) end
    timer.Remove("BattleBeats_NextTrack")
    timer.Remove("BattleBeats_CheckSound")

    if IsValid(btb.currentPreviewStation) then btb.FadeMusic(btb.currentPreviewStation, false) end

    local radio = createRadio(videoId)
    btb.currentPreviewStation = radio
    btb.currentPreviewTrack = radio:GetFileName()
    radio:SetVolume(btb.adjustVolume(radio:GetFileName(), nil, true))
    addToHistory(videoId)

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
    if radio then pushSettings(radio) end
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
