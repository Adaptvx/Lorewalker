local env = select(2, ...)
local Config = env.Config
local CallbackRegistry = env.modules:Import("packages\\callback-registry")
local LazyTimer = env.modules:Import("packages\\lazy-timer")
local SavedVariables = env.modules:Import("packages\\saved-variables")
local WoWClient = env.modules:Import("packages\\wow-client")
local TextToSpeech = env.modules:Import("@\\TextToSpeech")
local ControlCenter = env.modules:Import("@\\Dialog\\ControlCenter")
local ControlCenter_DataProvider = env.modules:Import("@\\Dialog\\ControlCenter\\DataProvider")
local TextPlaybackUtil = env.modules:Import("@\\Dialog\\TextPlaybackUtil")
local Dialog_TextToSpeech = env.modules:New("@\\Dialog\\TextToSpeech")

local UnitRace = UnitRace
local UnitSex = UnitSex
local GetBestMapForUnit = C_Map.GetBestMapForUnit
local GetMapInfo = C_Map.GetMapInfo
local TEXTTOSPEECH_RATE_MIN = TEXTTOSPEECH_RATE_MIN
local TEXTTOSPEECH_RATE_MAX = TEXTTOSPEECH_RATE_MAX
local UI_MAP_TYPE_ZONE = Enum.UIMapType.Zone
local ipairs = ipairs
local next = next
local pairs = pairs
local tonumber = tonumber
local type = type
local find = string.find
local format = string.format
local gsub = string.gsub
local match = string.match
local sub = string.sub
local max = math.max
local min = math.min
local tremove = table.remove
local wipe = table.wipe

local AUTOPLAY_DELAY = 0.3
local VOICE_FIELDS = { "voiceID", "rate", "volume" }
local DIALOGUE_VOICE = "TextToSpeech"
local PLAYER_VOICE = "TextToSpeech_PlayerVoice"
local PLAYER_RACE_ALIASES = {
    [25] = 24,
    [26] = 24,
    [70] = 52,
    [85] = 84,
    [91] = 86
}

local PLAYABLE_RACE_IDS = { 1, 2, 3, 4, 5, 6, 7, 8 }
if WoWClient.IS_RETAIL then
    PLAYABLE_RACE_IDS = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 22, 24, 27, 28, 29, 30, 31, 32, 34, 35, 36, 37, 52, 84, 86 }
elseif WoWClient.IS_CLASSIC_MISTS then
    PLAYABLE_RACE_IDS = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 22, 24 }
elseif WoWClient.IS_CLASSIC_TBC then
    PLAYABLE_RACE_IDS = { 1, 2, 3, 4, 5, 6, 7, 8, 10, 11 }
elseif WoWClient.IS_FOREVER then
    PLAYABLE_RACE_IDS = { 1, 2, 3, 4, 5, 6, 7, 8, 95, 96 }
end

local currentText = ""
local currentPlainText = ""
local currentTextIndices = nil
local currentContext = {}
local currentSessionType = nil
local playbackEntries = {}
local playbackText = nil
local currentSentenceRange = nil
local autoplayTimer = LazyTimer.New()
local playerVoice = nil
local selectedProfiles = {}
local isRefreshingSettings = false


local TTSUtil = {}
do
    function TTSUtil.GetOverrideID(race, gender, zone, emote)
        return format("%d:%d:%d:%d", race, gender, zone, emote and 1 or 0)
    end

    function TTSUtil.GetMatchingProfile(voiceKey, context, isEmote)
        local result, priorities = {}, {}
        local overrides = Config.DBGlobal:GetVariable(voiceKey .. "_Overrides") or {}

        for key, profile in pairs(overrides) do
            local race, gender, zone, emote
            if type(key) == "string" then race, gender, zone, emote = match(key, "^(%d+):([023]):(%d+):([01])$") end

            if race and type(profile) == "table" then
                race, gender, zone, emote = tonumber(race), tonumber(gender), tonumber(zone), tonumber(emote)
                if (race == 0 or race == context.race) and (gender == 0 or gender == context.gender) and (zone == 0 or zone == context.zone) and (emote == 0 or isEmote) then
                    local count = (race > 0 and 1 or 0) + (gender > 0 and 1 or 0) + (zone > 0 and 1 or 0) + emote
                    local priority = count * 16 + emote * 8 + (zone > 0 and 4 or 0) + (race > 0 and 2 or 0) + (gender > 0 and 1 or 0)

                    for _, field in ipairs(VOICE_FIELDS) do
                        if profile[field] ~= nil and (not priorities[field] or priority > priorities[field]) then
                            result[field] = profile[field]
                            priorities[field] = priority
                        end
                    end
                end
            end
        end

        return result
    end

    function TTSUtil.GetVoiceValue(voiceKey, profile, field)
        if profile and profile[field] ~= nil then return profile[field] end

        return Config.DBGlobal:GetVariable({ voiceKey .. "_DefaultVoice", field })
    end

    function TTSUtil.GetVoiceSettings(voiceKey, profile)
        local voiceID = TTSUtil.GetVoiceValue(voiceKey, profile, "voiceID")
        if not TextToSpeech.GetVoice(voiceID) then voiceID = TextToSpeech.GetDefaultVoiceID() end

        return {
            voiceID = voiceID,
            rate    = min(max(TTSUtil.GetVoiceValue(voiceKey, profile, "rate"), TEXTTOSPEECH_RATE_MIN or -10), TEXTTOSPEECH_RATE_MAX or 10),
            volume  = min(max(TTSUtil.GetVoiceValue(voiceKey, profile, "volume"), 0), 100)
        }
    end

    function TTSUtil.GetUnitVoiceContext(unit)
        local _, _, race = UnitRace(unit)
        local gender = UnitSex(unit)
        if gender ~= 2 and gender ~= 3 then gender = nil end
        return { race = race or 0, gender = gender }
    end

    function TTSUtil.GetDialogueVoiceSettings(isEmote, voiceSettings)
        if not voiceSettings[isEmote] then
            local profile = TTSUtil.GetMatchingProfile(DIALOGUE_VOICE, currentContext, isEmote)
            voiceSettings[isEmote] = TTSUtil.GetVoiceSettings(DIALOGUE_VOICE, profile)
        end

        return voiceSettings[isEmote]
    end

    function TTSUtil.QueueSentences(text, offset, lastIndex, settings, sourceIndices)
        if offset > lastIndex then return end

        local segment = sub(text, offset, lastIndex)
        local lastEntry = nil
        for _, sentenceRange in ipairs(TextPlaybackUtil.GetSentenceRanges(segment)) do
            local spokenText = gsub(sub(segment, sentenceRange.startIndex, sentenceRange.endIndex), "[<>]", "")
            spokenText = gsub(spokenText, "||", "|")
            if find(spokenText, "%S") then
                local queued, entry = TextToSpeech.SpeakText(spokenText, settings.voiceID, settings.rate, settings.volume)
                if queued then
                    lastEntry = entry
                    playbackEntries[entry] = sourceIndices and {
                        startIndex = sourceIndices[offset + sentenceRange.startIndex - 1],
                        endIndex   = sourceIndices[offset + sentenceRange.endIndex - 1]
                    } or false
                end
            end
        end
        return lastEntry
    end

    function TTSUtil.NotifyChanged()
        CallbackRegistry.Trigger("Dialog.TextToSpeechChanged")
    end

    function TTSUtil.NotifyPlaybackChanged()
        CallbackRegistry.Trigger("Dialog.TextToSpeechPlaybackChanged")
    end

    function TTSUtil.ClearPlayerVoice()
        if not playerVoice then return end

        local voice = playerVoice
        playerVoice = nil
        CallbackRegistry.Trigger("Dialog.PlayerVoiceChanged", voice.optionType, voice.optionKey)
        return voice.onFinished
    end

    function TTSUtil.OnPlaybackEntryStarted(_, entry)
        local sentenceRange = playbackEntries[entry]
        if not sentenceRange then return end

        currentSentenceRange = sentenceRange
        TTSUtil.NotifyPlaybackChanged()
    end

    function TTSUtil.OnPlaybackEntryFinished(_, entry)
        local sentenceRange = playbackEntries[entry]
        if sentenceRange == nil then return end

        playbackEntries[entry] = nil
        if playerVoice and entry == playerVoice.entry then
            local onFinished = TTSUtil.ClearPlayerVoice()
            onFinished()
            return
        end
        if not sentenceRange then return end

        if currentSentenceRange == sentenceRange then currentSentenceRange = nil end
        if not next(playbackEntries) then playbackText = nil end
        TTSUtil.NotifyPlaybackChanged()
    end

    function TTSUtil.UpdateDialogue(event)
        local text, sessionType

        if ControlCenter.GetQuestSessionType() then
            text = ControlCenter.GetQuestText()
            sessionType = "quest"
        elseif ControlCenter.GetGossipSessionType() then
            text = ControlCenter.GetGossipText()
            sessionType = "gossip"
        end
        text = text or ""

        local isUpdate = event == "ControlCenter.UpdateQuest" or event == "ControlCenter.UpdateGossip"
        if isUpdate and sessionType == currentSessionType and text == currentText then return end

        if not isUpdate or not autoplayTimer:GetScript("OnUpdate") then Dialog_TextToSpeech.Stop() end
        currentSessionType = sessionType
        currentText = text
        currentPlainText, currentTextIndices = TextPlaybackUtil.GetPlainTextWithSourceIndices(text)

        currentContext = TTSUtil.GetUnitVoiceContext(ControlCenter_DataProvider.GetInteractUnitID())
        currentContext.zone = Dialog_TextToSpeech.GetZoneID()
        TTSUtil.NotifyChanged()

        if autoplayTimer:GetScript("OnUpdate") or not Config.DBGlobal:GetVariable("TextToSpeech_Autoplay") then return end
        autoplayTimer.elapsed = 0
        autoplayTimer:Start(AUTOPLAY_DELAY)
    end

    function TTSUtil.CloseDialogue(event)
        if event == "ControlCenter.HideGossip" and currentSessionType ~= "gossip" then return end
        if event == "ControlCenter.HideQuest" and currentSessionType ~= "quest" then return end

        currentSessionType = nil
        currentText = ""
        currentPlainText = ""
        currentTextIndices = nil
        Dialog_TextToSpeech.Stop()
        TTSUtil.NotifyChanged()
    end

    function TTSUtil.OnVoicesChanged()
        if not TextToSpeech.IsAvailable() then
            local onFinished = playerVoice and playerVoice.onFinished
            Dialog_TextToSpeech.Stop()
            if onFinished then onFinished() end
        end

        TTSUtil.NotifyChanged()
        CallbackRegistry.Trigger("Setting.Refresh", true)
    end

    function TTSUtil.OnSettingChanged()
        if not Config.DBGlobal:GetVariable(DIALOGUE_VOICE) then Dialog_TextToSpeech.Stop() end

        TTSUtil.NotifyChanged()
    end

    function TTSUtil.CancelPlayerVoice()
        if playerVoice then Dialog_TextToSpeech.Stop() end
    end

    function TTSUtil.OnPlayerVoiceSettingChanged(_, enabled)
        if not enabled then TTSUtil.CancelPlayerVoice() end
    end

    function TTSUtil.StartSettingsRefresh()
        wipe(selectedProfiles)
        isRefreshingSettings = true
    end

    function TTSUtil.InvalidateSelectedProfile()
        wipe(selectedProfiles)
    end

    function TTSUtil.FinishSettingsRefresh()
        wipe(selectedProfiles)
        isRefreshingSettings = false
    end
end


function Dialog_TextToSpeech.IsEligible()
    return Config.DBGlobal and Config.DBGlobal:GetVariable(DIALOGUE_VOICE) and find(currentPlainText, "[^%s<>]") ~= nil
end

function Dialog_TextToSpeech.GetPlayableRaceIDs()
    return PLAYABLE_RACE_IDS
end

function Dialog_TextToSpeech.GetSelectedFilters(voiceKey)
    local race = Config.DBGlobal:GetVariable(voiceKey .. "_FilterRace")
    local gender = Config.DBGlobal:GetVariable(voiceKey .. "_FilterGender")
    if voiceKey == DIALOGUE_VOICE then
        return race, gender, Config.DBGlobal:GetVariable("TextToSpeech_FilterZone"), Config.DBGlobal:GetVariable("TextToSpeech_FilterEmote")
    end

    for _, playableRaceID in ipairs(PLAYABLE_RACE_IDS) do
        if race == playableRaceID then return race, gender, 0, false end
    end
    return 0, gender, 0, false
end

function Dialog_TextToSpeech.GetProfileKey(voiceKey, field)
    local race, gender, zone, emote = Dialog_TextToSpeech.GetSelectedFilters(voiceKey)
    if race == 0 and gender == 0 and zone == 0 and not emote then return { voiceKey .. "_DefaultVoice", field } end

    return { voiceKey .. "_Overrides", TTSUtil.GetOverrideID(race, gender, zone, emote), field }
end

function Dialog_TextToSpeech.GetZoneID()
    local mapID = GetBestMapForUnit("player")
    local fallback = mapID or 0
    local visited = {}

    while mapID and mapID > 0 and not visited[mapID] do
        visited[mapID] = true
        local info = GetMapInfo(mapID)
        if not info then break end
        if info.mapType == UI_MAP_TYPE_ZONE then return mapID end

        mapID = info.parentMapID
    end

    return fallback
end

function Dialog_TextToSpeech.GetRaceID()
    return currentContext.race or 0
end

function Dialog_TextToSpeech.GetSelectedProfile(voiceKey)
    if isRefreshingSettings and selectedProfiles[voiceKey] then return selectedProfiles[voiceKey] end

    local race, gender, zone, emote = Dialog_TextToSpeech.GetSelectedFilters(voiceKey)
    local profile = TTSUtil.GetMatchingProfile(voiceKey, { race = race, gender = gender, zone = zone }, emote)
    if isRefreshingSettings then selectedProfiles[voiceKey] = profile end
    return profile
end

function Dialog_TextToSpeech.GetSelectedValue(voiceKey, field)
    return TTSUtil.GetVoiceValue(voiceKey, Dialog_TextToSpeech.GetSelectedProfile(voiceKey), field)
end

function Dialog_TextToSpeech.ResetProfile(voiceKey)
    local key = Dialog_TextToSpeech.GetProfileKey(voiceKey, "voiceID")
    if key[1] == voiceKey .. "_DefaultVoice" then
        for _, field in ipairs(VOICE_FIELDS) do
            Config.DBGlobal:ResetVariable({ key[1], field })
        end
    else
        tremove(key)
        Config.DBGlobal:ResetVariable(key)
    end
end

function Dialog_TextToSpeech.IsDialoguePlaying()
    return playbackText ~= nil
end

function Dialog_TextToSpeech.GetPlaybackState(text)
    if playbackText and playbackText == text then return true, currentSentenceRange end
    return false
end

function Dialog_TextToSpeech.Stop()
    autoplayTimer:Stop()
    if not next(playbackEntries) then return end

    local wasPlayingDialogue = playbackText ~= nil
    wipe(playbackEntries)
    playbackText, currentSentenceRange = nil, nil
    TextToSpeech.StopSpeakingText()
    TTSUtil.ClearPlayerVoice()
    if wasPlayingDialogue then TTSUtil.NotifyPlaybackChanged() end
end

function Dialog_TextToSpeech.Play()
    if playerVoice or not Dialog_TextToSpeech.IsEligible() or not TextToSpeech.IsAvailable() then return false end

    Dialog_TextToSpeech.Stop()

    local voiceSettings = {}
    local offset = 1
    while offset <= #currentPlainText do
        local startIndex, endIndex = find(currentPlainText, "<[^<>]*>", offset)
        local settings = TTSUtil.GetDialogueVoiceSettings(false, voiceSettings)
        if not startIndex then
            TTSUtil.QueueSentences(currentPlainText, offset, #currentPlainText, settings, currentTextIndices)
            break
        end

        TTSUtil.QueueSentences(currentPlainText, offset, startIndex - 1, settings, currentTextIndices)
        TTSUtil.QueueSentences(currentPlainText, startIndex, endIndex, TTSUtil.GetDialogueVoiceSettings(true, voiceSettings), currentTextIndices)
        offset = endIndex + 1
    end

    if not next(playbackEntries) then return false end

    playbackText = currentText
    TTSUtil.NotifyPlaybackChanged()
    return true
end

function Dialog_TextToSpeech.Toggle()
    if playerVoice then return end
    if next(playbackEntries) then
        Dialog_TextToSpeech.Stop()
    else
        Dialog_TextToSpeech.Play()
    end
end

function Dialog_TextToSpeech.PlaySample(voiceKey)
    if playerVoice or not TextToSpeech.IsAvailable() then return false end

    Dialog_TextToSpeech.Stop()
    local settings = TTSUtil.GetVoiceSettings(voiceKey, Dialog_TextToSpeech.GetSelectedProfile(voiceKey))
    local text = env.L["CONFIG_TTS_SAMPLE_TEXT"]
    return TTSUtil.QueueSentences(text, 1, #text, settings) ~= nil
end

function Dialog_TextToSpeech.IsPlayerVoicePlaying(optionType, optionKey)
    return playerVoice ~= nil and (not optionType or (playerVoice.optionType == optionType and playerVoice.optionKey == optionKey))
end

function Dialog_TextToSpeech.PlayPlayerVoice(optionType, optionKey, text, onFinished)
    if playerVoice then return true end
    if not Config.DBGlobal:GetVariable(DIALOGUE_VOICE) or not Config.DBGlobal:GetVariable(PLAYER_VOICE) or not TextToSpeech.IsAvailable() or not text then return false end

    local plainText = TextPlaybackUtil.GetPlainTextWithSourceIndices(text)
    if not find(plainText, "[^%s<>]") then return false end

    Dialog_TextToSpeech.Stop()
    local context = TTSUtil.GetUnitVoiceContext("player")
    context.race = PLAYER_RACE_ALIASES[context.race] or context.race
    local profile = TTSUtil.GetMatchingProfile(PLAYER_VOICE, context)
    local settings = TTSUtil.GetVoiceSettings(PLAYER_VOICE, profile)
    local entry = TTSUtil.QueueSentences(plainText, 1, #plainText, settings)
    if not entry then return false end

    playerVoice = { entry = entry, optionType = optionType, optionKey = optionKey, onFinished = onFinished }
    CallbackRegistry.Trigger("Dialog.PlayerVoiceChanged", optionType, optionKey)
    return true
end


autoplayTimer:SetAction(function()
    if Config.DBGlobal:GetVariable("TextToSpeech_Autoplay") then Dialog_TextToSpeech.Play() end
end)

CallbackRegistry.Add("ControlCenter.ShowGossip", TTSUtil.UpdateDialogue, 1)
CallbackRegistry.Add("ControlCenter.ShowQuest", TTSUtil.UpdateDialogue, 1)
CallbackRegistry.Add("ControlCenter.UpdateGossip", TTSUtil.UpdateDialogue, 1)
CallbackRegistry.Add("ControlCenter.UpdateQuest", TTSUtil.UpdateDialogue, 1)
CallbackRegistry.Add("ControlCenter.HideGossip", TTSUtil.CloseDialogue, 1)
CallbackRegistry.Add("ControlCenter.HideQuest", TTSUtil.CloseDialogue, 1)
CallbackRegistry.Add("ControlCenter.SessionEnd", TTSUtil.CloseDialogue, 1)
CallbackRegistry.Add("ControlCenter.SessionClosing", TTSUtil.CancelPlayerVoice)
CallbackRegistry.Add("GOSSIP_OPTIONS_REFRESHED", TTSUtil.CancelPlayerVoice)
CallbackRegistry.Add("ControlCenter.ModeChanged", Dialog_TextToSpeech.Stop)
CallbackRegistry.Add("TextToSpeech.VoicesChanged", TTSUtil.OnVoicesChanged)
CallbackRegistry.Add("TextToSpeech.PlaybackEntryStarted", TTSUtil.OnPlaybackEntryStarted)
CallbackRegistry.Add("TextToSpeech.PlaybackEntryFinished", TTSUtil.OnPlaybackEntryFinished)
CallbackRegistry.Add("Setting.Refresh", TTSUtil.StartSettingsRefresh, -1)
CallbackRegistry.Add("Setting.ValueChanged", TTSUtil.InvalidateSelectedProfile)
CallbackRegistry.Add("Setting.Refresh", TTSUtil.FinishSettingsRefresh, 1)
SavedVariables.OnChange("LorewalkerDB_Global", DIALOGUE_VOICE, TTSUtil.OnSettingChanged)
SavedVariables.OnChange("LorewalkerDB_Global", PLAYER_VOICE, TTSUtil.OnPlayerVoiceSettingChanged)
