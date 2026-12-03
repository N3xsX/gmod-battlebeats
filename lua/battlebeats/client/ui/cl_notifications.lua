local btb = BATTLEBEATS

local TL, TC, TR, TT = TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP
local L = language.GetPhrase

local showNotificationVisualizer = CreateClientConVar("battlebeats_show_notification_visualizer", "1", true, false, "", 0, 1)
local showNotificationPackName = CreateClientConVar("battlebeats_show_notification_pack_name", "1", true, false, "", 0, 1)
local skipNombat = CreateClientConVar("battlebeats_skip_nombat_names", "1", true, false, "", 0, 1)
local showBar = CreateClientConVar("battlebeats_show_status_bar", "1", true, false, "", 0, 1)
local upNext = CreateClientConVar("battlebeats_show_notification_upnext", "1", true, false, "", 0, 1)

btb.packPrefixes = {
    "BattleBeats",
    "Nombat",
    "SBM DLC",
    "SBM",
    "16th Note",
    "16thNote",
    "Action Music",
    "Dynamo Pack",
    "Dynamo",
    "MP3 Radio",
    "Working Record Player"
}

local stripCache = {}

function btb.FormatTime(seconds)
    if not seconds or seconds < 0 then return "0:00" end
    local time = string.ToMinutesSeconds(math.floor(seconds))
    time = string.gsub(time, "^0(%d:)", "%1")
    return time
end

local function capitalizeLetters(str)
    str = string.Trim(str)
    str = str:lower()
    -- every first letter
    str = str:gsub("(%S)(%S*)", function(a, b)
        return a:upper() .. b
    end)
    -- . ! ? _ - space
    str = str:gsub("([%.%!%?%_%-]%s*)(%l)", function(punct, letter)
        return punct .. letter:upper()
    end)
    -- ( [ {
    str = str:gsub("([%(%[%{])(%l)", function(open, letter)
        return open .. letter:upper()
    end)
    return str
end

function btb.FormatTrackName(trackName)
    trackName = string.GetFileFromFilename(trackName)
    trackName = string.StripExtension(trackName)
    trackName = string.gsub(trackName, "(_%d%d%d)$", "") -- remove numbers from the end of the track name (for SBM packs)
    trackName = capitalizeLetters(trackName)
    return trackName
end

local c100100100 = Color(100, 100, 100)
local c000200 = Color(0, 0, 0, 200)
local gradient = surface.GetTextureID("gui/gradient_up")
local animDur = 0.25
local trackNotification = nil

local statusTexts = {
    loading = "Loading...",
    ad = "Ad playing...",
    buffering = "Buffering..."
}

function btb.drawIndeterminateBar(x, y, w, h, color, bgColor)
    draw.RoundedBox(4, x, y, w, h, bgColor or c100100100)
    local segmentW = w * 0.3
    local pos = (CurTime() * 0.8 % 1) * (w + segmentW) - segmentW
    local from = math.max(pos, 0)
    local to = math.min(pos + segmentW, w)
    if to > from then
        draw.RoundedBox(2, x + from, y, to - from, h, color)
    end
end

local function getRadioStation()
    local station = btb.currentPreviewStation
    if IsValid(station) and station.isYoutube then return station end
end

local function setNotificationText(panel, text)
    surface.SetFont("BattleBeats_Notification_Font")
    panel.displayName = text
    panel.textWidth = surface.GetTextSize(text)
    panel.isScrolling = panel.textWidth > 280
    panel.textX = 10
end

local function scheduleNotificationHide(panel)
    if panel.hideScheduled then return end
    panel.hideScheduled = true

    if GetConVar("battlebeats_persistent_notification"):GetBool() then return end

    timer.Simple(panel.isScrolling and 12 or 6, function()
        if IsValid(panel) and panel == trackNotification then btb.HideNotification() end
    end)
end

local function collapsePanel(panel)
    panel.isHiding = true
    local finalW, finalH = panel:GetWide(), panel:GetTall()
    local finalX, finalY = panel:GetPos()

    panel:SizeTo(finalW, 10, animDur, 0, -1, function()
        if IsValid(panel) then
            panel:SizeTo(10, 10, animDur, 0, -1, function()
                if IsValid(panel) then
                    panel:Remove()
                end
            end)
        end
    end)
    panel:AlphaTo(0, 0.40, 0)

    local stage = 1
    local animStart = CurTime()

    panel.Think = function(self)
        local t = (CurTime() - animStart) / animDur
        if stage == 1 then
            local curW, curH = self:GetSize()
            self:SetPos(finalX + (finalW - curW) / 2, finalY + (finalH - curH) / 2)
            if t >= 1 then
                stage = 2
                animStart = CurTime()
            end
        elseif stage == 2 then
            local curW, curH = self:GetSize()
            self:SetPos(finalX + (finalW - curW) / 2, finalY + (finalH - curH) / 2)
            if t >= 1 then
                self.Think = nil
            end
        end
    end
end

function btb.HideNotification()
    local override = hook.Run("BattleBeats_PreHideNotification")
    if override == true then return end
    if not IsValid(trackNotification) then return end
    if trackNotification.upNext then
        trackNotification.pendingHide = true
        return
    end
    collapsePanel(trackNotification)
end

local function expandPanel(panel, finalX, finalY, finalWidth, finalHeight, onDone)
    if not IsValid(panel) then return end
    local startW, startH = 10, 10
    local startX = finalX + (finalWidth - startW) / 2
    local startY = finalY + (finalHeight - startH) / 2
    panel:SetSize(startW, startH)
    panel:SetPos(startX, startY)
    panel:SetAlpha(0)
    panel:AlphaTo(255, 0.40, 0)

    local stage = 1
    local animStart = CurTime()

    panel:SizeTo(finalWidth, startH, animDur, 0, -1, function()
        local curW = panel:GetWide()
        panel:SetPos(finalX + (finalWidth - curW) / 2, finalY + (finalHeight - startH) / 2)
        panel:SizeTo(finalWidth, finalHeight, animDur, 0, -1, function()
            if onDone then onDone(panel) end
        end)
    end)

    panel.Think = function(self)
        local t = (CurTime() - animStart) / animDur
        if stage == 1 then
            local curW, curH = self:GetSize()
            self:SetPos(finalX + (finalWidth - curW) / 2, finalY + (finalHeight - curH) / 2)
            if t >= 1 then
                stage = 2
                animStart = CurTime()
            end
        elseif stage == 2 then
            local curW, curH = self:GetSize()
            self:SetPos(finalX + (finalWidth - curW) / 2, finalY + (finalHeight - curH) / 2)
            if t >= 1 then
                self.Think = nil
            end
        end
    end
end

function btb.stripPackPrefix(name)
    if not name then return "" end
    if stripCache[name] then
        return stripCache[name]
    end
    local original = name
    local lname = name:lower()
    for _, prefix in ipairs(btb.packPrefixes) do
        local esc = prefix:gsub("([%(%)%[%]%-%_%.])", "%%%1")
        local lprefix = esc:lower()
        local pattern = "^%s*[%[%(%<]*%s*" .. lprefix .. "%s*[%]%)%>]*%s*[%-–—:%|%!]*%s*"
        local startpos, endpos = lname:find(pattern)
        if startpos and startpos == 1 then
            local rend = endpos
            local candidate = original:sub(1, endpos):match(pattern)
            if candidate then
                rend = #candidate
            end
            local clean = original:sub(rend + 1)
            clean = clean:gsub("^[%s%p]+", ""):gsub("^%s+", ""):Trim()
            if clean ~= "" then
                stripCache[name] = clean
                return clean
            end
        end
    end
    local result = original:Trim()
    stripCache[name] = result
    return result
end

local function getPackName(trackName)
    local packName = btb.getTrackData(trackName, true).pack
    if not packName then return L("btb.notification.unknown_pack") end
    return btb.stripPackPrefix(packName)
end

local finalWidth, finalHeight = 300, 80

local notifId = "notification"
local notifDefaultX, notifDefaultY = 0.994, 0.18
local legacyChecked = false
local function migrateLegacyPosition()
    if legacyChecked then return end
    legacyChecked = true
    if btb.hasHudPos(notifId) then return end
    local legacyX = CreateClientConVar("battlebeats_notif_x", "-1", true, false)
    local legacyY = CreateClientConVar("battlebeats_notif_y", "-1", true, false)
    local px, py = legacyX:GetInt(), legacyY:GetInt()
    if px >= 0 and py >= 0 then
        local fx, fy = btb.pixelsToHudPos(px, py, finalWidth, finalHeight)
        btb.setHudPos(notifId, fx, fy)
    end
    legacyX:SetString("-1")
    legacyY:SetString("-1")
end

local function getNotificationPos()
    migrateLegacyPosition()
    local fx, fy = btb.getHudPos(notifId, notifDefaultX, notifDefaultY)
    return btb.hudPosToPixels(fx, fy, finalWidth, finalHeight)
end
local mfloor = math.floor
local mClamp = math.Clamp
local mlog = math.log
local Lerp = Lerp

local cGold = Color(255, 215, 0)
local upNextRadius = 16
local upNextBarX, upNextBarY, upNextBarW, upNextBarH = 40, 60, 216, 5

local function paintUpNext(self, w, h)
    local up = self.upNext
    if not up then return end

    draw.RoundedBoxEx(upNextRadius, 0, 0, w, upNextRadius, c000200, true, true, false, false)
    surface.SetDrawColor(c000200)
    surface.DrawRect(0, upNextRadius, w, h - upNextRadius)
    draw.SimpleText("UP NEXT", "BattleBeats_Notification_Font_Misc", upNextBarX + upNextBarW / 2, 10, color_white, TC)
    surface.SetTexture(gradient)
    surface.DrawTexturedRect(0, 0, w, h)

    if up.isScrolling then
        up.textX = up.textX - (50 * FrameTime())
        if up.textX < -up.textWidth - 50 then
            up.textX = up.textX + up.textWidth + 40
        end
        draw.SimpleText(up.name, "BattleBeats_Notification_Font", up.textX + 30, 25, cGold, TL)
        draw.SimpleText(up.name, "BattleBeats_Notification_Font", up.textX + up.textWidth + 70, 25, cGold, TL)
    else
        draw.SimpleText(up.name, "BattleBeats_Notification_Font", 150, 25, cGold, TC)
    end

    local station = up.isPreview and btb.currentPreviewStation or getRadioStation()
    local remaining = IsValid(station) and math.max(station:GetLength() - station:GetTime(), 0) or 0
    local fraction = mClamp(remaining / up.leadTime, 0, 1)

    draw.RoundedBox(4, upNextBarX, upNextBarY, upNextBarW, upNextBarH, c100100100)
    draw.RoundedBox(4, upNextBarX, upNextBarY, upNextBarW * fraction, upNextBarH, cGold)
end

function btb.ShowTrackNotification(trackName, inCombat, isPreviewedTrack)
    if not trackName then return end
    local override = hook.Run("BattleBeats_PreShowNotification", trackName, inCombat, isPreviewedTrack)
    if override == true then return end

    local radio = isPreviewedTrack and getRadioStation() or nil
    local packName, displayName

    if radio then
        packName = "YouTube"
        displayName = radio:getTitle() ~= "" and radio:getTitle() or "YouTube"
    else
        packName = getPackName(trackName)
        local aliasName = btb.getTrackData(trackName).alias
        trackName = btb.FormatTrackName(trackName)
        displayName = aliasName or trackName
    end

    if istable(override) then
        if isstring(override.trackName) then
            displayName = override.trackName
        end
        if isstring(override.packName) then
            packName = override.packName
        end
        if isnumber(override.type) then
            local otype = math.Clamp(override.type, 1, 3)
            isPreviewedTrack = (otype == 3)
            inCombat = (otype == 2)
        end
    end

    if not radio and string.match(displayName:lower(), "^[ca]%d+$") and skipNombat:GetBool() then -- if the name of the track is letter A or C then skip it
        if IsValid(trackNotification) then btb.HideNotification() end
        return
    end

    if IsValid(trackNotification) then
        trackNotification:Remove()
    end

    local finalX, finalY = getNotificationPos()

    local panel = vgui.Create("DPanel")
    panel.startTime = CurTime()
    trackNotification = panel
    panel:SetAlpha(0)

    panel.packName = packName
    panel.hideScheduled = not radio
    setNotificationText(panel, displayName)

    if radio and radio:isBusy() then
        panel.status = radio:getStatus()
        panel.statusText = radio:getStatusText()
    end

    timer.Simple(0.1, function() -- delay to prevent animation breaking when called during Initialization
        expandPanel(panel, finalX, finalY, finalWidth, finalHeight)
    end)

    local radius = 16
    local textColor = inCombat and Color(255, 165, 0) or Color(0, 255, 0) -- green = ambient, orange = in combat, gold = preview
    textColor = isPreviewedTrack and Color(255, 215, 0) or textColor
    local lastAmplitudes = {}

    local barWidth = 8
    local bars = 24

    local progressBarX, progressBarY = 40, 60
    local progressBarWidth, progressBarHeight = 216, 5

    --local from = L("btb.notification.from")

    local fft = {}
    panel.Paint = function(self, w, h)
        if self.upNext then return paintUpNext(self, w, h) end
        draw.RoundedBoxEx(radius, 0, 0, w, radius, c000200, true, true, false, false)
        surface.SetDrawColor(c000200)
        surface.DrawRect(0, radius, w, h - radius)
        local statusLabel = self.status and (self.statusText or statusTexts[self.status])
        local headerText = statusLabel or "#btb.notification.now_playing"
        draw.SimpleText(headerText, "BattleBeats_Notification_Font_Misc", progressBarX + progressBarWidth / 2, 10, color_white, TC)
        surface.SetTexture(gradient)
        surface.DrawTexturedRect(0, 0, w, h)

        local yBase = h
        local station = isPreviewedTrack and btb.currentPreviewStation or btb.currentStation
        if IsValid(station) and showNotificationVisualizer:GetBool() then
            if station:FFT(fft, 0) then
                local vol = math.min(station:GetVolume(), 2)
                surface.SetDrawColor(textColor.r, textColor.g, textColor.b, 100)
                for i = 1, bars do
                    local idx
                    if i <= bars / 2 then
                        idx = i
                    else
                        local t = (i - bars / 2) / (bars / 2)
                        idx = mfloor((#fft) ^ t)
                    end

                    local amp = fft[idx] or 0
                    if i <= bars / 2 then
                        amp = amp * 2
                    end

                    local boost = Lerp(i / bars, 1, 3)
                    local scaled

                    if vol <= 0 then
                        scaled = 0
                    else
                        local boostedAmp = amp * boost * (6 * vol)
                        scaled = mlog(1 + boostedAmp)
                    end

                    lastAmplitudes[i] = lastAmplitudes[i] or 0
                    lastAmplitudes[i] = Lerp(FrameTime() * 5, lastAmplitudes[i], scaled)

                    local height = mClamp(lastAmplitudes[i] * 60, 1, 60)
                    local x = 7 + (i - 1) * (barWidth + 4)
                    surface.DrawTexturedRect(x, yBase - height, barWidth, height)
                end
            else
                lastAmplitudes = {}
            end
        end

        if self.isScrolling then
            self.textX = self.textX - (50 * FrameTime())
            if self.textX < -self.textWidth - 50 then
                self.textX = self.textX + self.textWidth + 40
            end
            draw.SimpleText(self.displayName, "BattleBeats_Notification_Font", self.textX + 30, 25, textColor, TL)
            draw.SimpleText(self.displayName, "BattleBeats_Notification_Font", self.textX + self.textWidth + 70, 25, textColor, TL)
        else
            draw.SimpleText(self.displayName, "BattleBeats_Notification_Font", 150, 25, textColor, TC)
        end

        if statusLabel and showBar:GetBool() then
            btb.drawIndeterminateBar(progressBarX, progressBarY, progressBarWidth, progressBarHeight, textColor)
        elseif showBar:GetBool() then
            local currentTime = IsValid(station) and station:GetTime() or 0
            local trackDuration = IsValid(station) and station:GetLength() or 0
            local progress = trackDuration > 0 and math.Clamp(currentTime / trackDuration, 0, 1) or 0
            local elapsedTime = CurTime() - self.startTime
            if mfloor(elapsedTime % 30) < 4 and showNotificationPackName:GetBool() then -- text visible for 4 seconds every 30 seconds
                draw.SimpleText(self.packName, "CenterPrintText", progressBarX + progressBarWidth / 2, progressBarY - 6, color_white, TC)
            else
                draw.RoundedBox(4, progressBarX, progressBarY, progressBarWidth, progressBarHeight, c100100100)
                draw.RoundedBox(4, progressBarX, progressBarY, progressBarWidth * progress, progressBarHeight, textColor)
                draw.SimpleText(btb.FormatTime(currentTime), "CenterPrintText", progressBarX - 5, progressBarY - 6, color_white, TR)
                draw.SimpleText(btb.FormatTime(trackDuration), "CenterPrintText", progressBarX + progressBarWidth + 5, progressBarY - 6, color_white, TL)
            end
        elseif showNotificationPackName:GetBool() then
            draw.SimpleText(self.packName, "CenterPrintText", progressBarX + progressBarWidth / 2, progressBarY - 6, color_white, TC)
        end
    end

    if radio then
        if not panel.status then scheduleNotificationHide(panel) end
    elseif not GetConVar("battlebeats_persistent_notification"):GetBool() then
        timer.Simple(panel.isScrolling and 12 or 6, function()
            if IsValid(panel) then btb.HideNotification() end
        end)
    end
end

--MARK:Up next

local function createUpNextPanel()
    if IsValid(trackNotification) then trackNotification:Remove() end

    local panel = vgui.Create("DPanel")
    trackNotification = panel
    panel.upNextOnly = true
    panel.pendingHide = true
    panel.Paint = paintUpNext
    panel:SetAlpha(0)

    local finalX, finalY = getNotificationPos()
    expandPanel(panel, finalX, finalY, finalWidth, finalHeight)
    return panel
end

function btb.showUpNextNotification(title, playlistName, leadTime, isPreview)
    if not upNext:GetBool() then return end
    if not isstring(title) then return end
    leadTime = leadTime or 10

    local panel = trackNotification
    if not IsValid(panel) or panel.isHiding then
        panel = createUpNextPanel()
    end

    if panel.upNext and panel.upNext.name == title then
        panel.upNext.leadTime = leadTime
        return
    end

    surface.SetFont("BattleBeats_Notification_Font")
    local textWidth = surface.GetTextSize(title)
    panel.upNext = {
        name = title,
        leadTime = leadTime,
        isPreview = isPreview,
        textWidth = textWidth,
        isScrolling = textWidth > 280,
        textX = 10
    }
end

function btb.hideUpNextNotification()
    local panel = trackNotification
    if not IsValid(panel) or not panel.upNext then return end
    panel.upNext = nil
    if panel.pendingHide and not panel.isHiding then collapsePanel(panel) end
end

function btb.updateNotification(data)
    if not istable(data) then return false end

    if not IsValid(trackNotification) or trackNotification.isHiding or trackNotification.upNextOnly then
        local radio = getRadioStation()
        local previewCvar = GetConVar("battlebeats_show_preview_notification")
        local allowed = not previewCvar or previewCvar:GetBool()
        if not data.status or not radio or radio.dead or not allowed then return false end

        btb.ShowTrackNotification(radio:GetFileName(), false, true)
        return IsValid(trackNotification)
    end

    local panel = trackNotification

    if isstring(data.trackName) and data.trackName ~= panel.displayName then
        setNotificationText(panel, data.trackName)
    end

    if isstring(data.packName) then
        panel.packName = data.packName
    end

    if data.status ~= nil then
        panel.status = data.status or nil
        panel.statusText = data.status and data.statusText or nil
    end

    if not panel.status then scheduleNotificationHide(panel) end

    return true
end

local mockTextColor = Color(0, 255, 0)
local function paintNotificationMock(x, y, w, h)
    draw.RoundedBoxEx(upNextRadius, x, y, w, upNextRadius, c000200, true, true, false, false)
    surface.SetDrawColor(c000200)
    surface.DrawRect(x, y + upNextRadius, w, h - upNextRadius)
    draw.SimpleText(L("btb.notification.now_playing"), "BattleBeats_Notification_Font_Misc", x + upNextBarX + upNextBarW / 2, y + 10, color_white, TC)
    surface.SetTexture(gradient)
    surface.DrawTexturedRect(x, y, w, h)
    draw.SimpleText("Example Track", "BattleBeats_Notification_Font", x + 150, y + 25, mockTextColor, TC)
    draw.RoundedBox(4, x + upNextBarX, y + upNextBarY, upNextBarW, upNextBarH, c100100100)
    draw.RoundedBox(4, x + upNextBarX, y + upNextBarY, upNextBarW * 0.4, upNextBarH, mockTextColor)
    draw.SimpleText("1:23", "CenterPrintText", x + upNextBarX - 5, y + upNextBarY - 6, color_white, TR)
    draw.SimpleText("4:56", "CenterPrintText", x + upNextBarX + upNextBarW + 5, y + upNextBarY - 6, color_white, TL)
end

local function editPos()
    migrateLegacyPosition()
    btb.openPositionEditor(notifId, finalWidth, finalHeight, paintNotificationMock, {
        defaultX = notifDefaultX,
        defaultY = notifDefaultY,
        onOpen = function()
            if IsValid(trackNotification) then trackNotification:SetVisible(false) end
            if IsValid(btb.frame) then btb.frame:SetVisible(false) end
        end,
        onClose = function(saved)
            if IsValid(trackNotification) then
                trackNotification:SetVisible(true)
                if saved and not trackNotification.isHiding then
                    trackNotification:SetPos(getNotificationPos())
                end
            end
            if IsValid(btb.frame) then btb.frame:SetVisible(true) end
        end
    })
end

concommand.Add("battlebeats_edit_notification_pos", function()
    editPos()
end)

hook.Add("OnScreenSizeChanged", "battlebeats_notif_resize", function()
    if IsValid(trackNotification) and not trackNotification.isHiding and not trackNotification.Think then
        trackNotification:SetPos(getNotificationPos())
    end
end)
