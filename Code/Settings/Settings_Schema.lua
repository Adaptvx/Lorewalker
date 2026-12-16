--[[
    widgetName:                         string|function (containers)
    widgetDecsription:                  Settings_Define.Descriptor
    widgetType:                         Settings_Enum.WidgetType
    widgetTransparent:                  boolean

    Shared:
        key:                            string|table|function
        set:                            function

    Tab:
        widgetTab_isFooter:             boolean

    Title:
        widgetTitle_info:               Settings_Define.TitleInfo

    Container:
        widgetContainer_isNested:       boolean

    Text:

    Range:
        widgetRange_min:                number|function
        widgetRange_max:                number|function
        widgetRange_step:               number|function
        widgetRange_textFormatting      string (%s: value)
        widgetRange_textFormattingFunc: function

    Button:
        widgetButton_text:              string
        widgetButton_refreshOnClick:    boolean

    CheckButton:

    SelectionMenu:
        widgetSelectionMenu_data:       table|function
        widgetSelectionMenu_get:        function
        widgetSelectionMenu_set:        function

    Color Input:

    Input:
        widgetInput_placeholder:        string|function

    Binding Button:
        widgetBindingButton_action:     env.Enum.Actions

    disableWhen:                        function
    showWhen:                           function
    indent:                             number
    children:                           table
]]

local env = select(2, ...)
local Config = env.Config
local L = env.L
local UIFont = env.modules:Import("packages\\ui-font")
local InputHandler = env.modules:Import("packages\\input-handler")
local LazyTimer = env.modules:Import("packages\\lazy-timer")
local SharedUtil = env.modules:Import("@\\Dialog\\SharedUtil")
local Dialog_TextToSpeech = env.modules:Import("@\\Dialog\\TextToSpeech")
local TextToSpeech = env.modules:Import("@\\TextToSpeech")
local Modes_ModeHandler = env.modules:Import("@\\Dialog\\Modes\\ModeHandler")
local Settings_Define = env.modules:Import("@\\Settings\\Define")
local Settings_Enum = env.modules:Import("@\\Settings\\Enum")
local Settings_Preload = env.modules:Import("@\\Settings\\Preload")
local Settings_Schema = env.modules:New("@\\Settings\\Schema")

Settings_Schema.BINDING_BUTTON_OPTIONS = {
    manager            = InputHandler.Keybindings,
    textFormattingFunc = SharedUtil.GetHotkeyText,
    getDevice          = function()
        return Config.DBGlobal:GetVariable("BindingDevice")
    end,
    isAllowed          = function(key, device)
        return device == Config.DBGlobal:GetVariable("BindingDevice") and not key:find("BUTTON%d+") and not key:find("MOUSEWHEEL")
    end
}

local SettingsPrompt = _G[Settings_Preload.FRAME_NAME].Prompt

local MODE_NAMES = {
    [env.Enum.Mode.Classic]   = L["CONFIG_DIALOGUE_MODE_CLASSIC"],
    [env.Enum.Mode.Immersive] = L["CONFIG_DIALOGUE_MODE_IMMERSIVE"],
    [env.Enum.Mode.Story]     = L["CONFIG_DIALOGUE_MODE_STORY"]
}

local function GetEffectsMode()
    return Config.DBGlobal:GetVariable("EffectsMode") or Modes_ModeHandler.GetMode()
end

local function EffectsKey(key)
    return function() return Config.GetEffectsKey(key, GetEffectsMode()) end
end

local function GetEffectsValue(key)
    return Config.GetEffectsVariable(key, GetEffectsMode())
end

local function HandleAccept()
    Config.DBGlobal:Wipe()
    ReloadUI()
end

local function HandleRestorePositionsAccept()
    Config.DBGlobal:SetVariable("dialogFrameBounds", nil)
    Config.DBGlobal:SetVariable("immersiveChatBubbleBounds", nil)
    Config.DBGlobal:SetVariable("storyDialogBoxBounds", nil)
    Config.DBGlobal:SetVariable("optionsBoxBounds", nil)
    ReloadUI()
end

local function HandleCameraEffectsReset()
    local mode = GetEffectsMode()
    for _, effectName in ipairs({
        "Zoom",
        "ShowVignette",
        "PitchLimit",
        "Fov",
        "Pan",
        "ShoulderOffset",
        "HeadMovementStrength",
        "FocusInteractTarget",
        "FocusInteractTargetPitchStrength",
        "FocusInteractTargetYawStrength"
    }) do
        Config.DBGlobal:ResetVariable(Config.GetEffectsKey("CameraEffects_" .. effectName, mode))
        Config.DBGlobal:ResetVariable(Config.GetEffectsKey("CameraEffects_" .. effectName .. "Enabled", mode))
    end
end

local RESET_PROMPT = {
    text         = L["CONFIG_GENERAL_OTHER_RESETPROMPT"],
    options      = {
        {
            text     = L["CONFIG_GENERAL_OTHER_RESETPROMPT_YES"],
            callback = HandleAccept
        },
        {
            text     = L["CONFIG_GENERAL_OTHER_RESETPROMPT_NO"],
            callback = nil
        }
    },
    hideOnEscape = true,
    timeout      = 10
}

local RESTORE_POSITIONS_PROMPT = {
    text         = L["CONFIG_APPEARANCE_POSITION_RESTOREPOSITIONS_PROMPT"],
    options      = {
        {
            text     = L["CONFIG_APPEARANCE_POSITION_RESTOREPOSITIONS_PROMPT_YES"],
            callback = HandleRestorePositionsAccept
        },
        {
            text     = L["CONFIG_APPEARANCE_POSITION_RESTOREPOSITIONS_PROMPT_NO"],
            callback = nil
        }
    },
    hideOnEscape = true,
    timeout      = 10
}

do -- Schema
    local TTSPlayerRaces = {}
    local TTSDialogueRaces = {}
    local TTSGenders = { 0, 2, 3 }
    local TTSZones = {}
    local TTSSampleTimer = LazyTimer.New()

    local function BuildTTSOptions(options, selected)
        table.sort(options, function(a, b)
            if a.name == b.name then return a.id < b.id end
            return a.name < b.name
        end)

        local names, values = { L["CONFIG_TTS_ANY"] }, { 0 }
        local hasSelected = not selected or selected == 0

        for _, option in ipairs(options) do
            names[#names + 1] = option.name
            values[#values + 1] = option.id
            if option.id == selected then hasSelected = true end
        end

        if not hasSelected then
            names[#names + 1] = tostring(selected)
            values[#values + 1] = selected
        end

        return names, values
    end
    local function GetTTSOptionIndex(options, value)
        for index, option in ipairs(options) do
            if option == value then return index end
        end

        return 1
    end
    local function GetTTSRaceOptions(voiceKey)
        local options, seen = {}, {}

        local function AddRace(id, includeUnknown)
            if not id or id <= 0 or seen[id] then return end

            local info = C_CreatureInfo and C_CreatureInfo.GetRaceInfo and C_CreatureInfo.GetRaceInfo(id)
            local name = info and info.raceName
            if not name or name == "" then
                if not includeUnknown then return end
                name = tostring(id)
            end

            options[#options + 1] = { id = id, name = name }
            seen[id] = true
        end

        if voiceKey ~= "TextToSpeech" then
            for _, id in ipairs(Dialog_TextToSpeech.GetPlayableRaceIDs()) do
                AddRace(id)
            end
            return BuildTTSOptions(options)
        end

        for id = 1, 100 do
            AddRace(id)
        end

        for _, id in pairs(Enum.Race or {}) do
            if type(id) == "number" and id > 0 then AddRace(id) end
        end

        local _, _, playerRace = UnitRace("player")
        AddRace(playerRace)
        AddRace(Dialog_TextToSpeech.GetRaceID())
        local selectedRace = Config.DBGlobal:GetVariable(voiceKey .. "_FilterRace")
        AddRace(selectedRace, true)

        for key in pairs(Config.DBGlobal:GetVariable(voiceKey .. "_Overrides") or {}) do
            if type(key) == "string" then
                AddRace(tonumber(string.match(key, "^(%d+):[023]:%d+:[01]$")), true)
            end
        end

        return BuildTTSOptions(options, selectedRace)
    end
    local function GetTTSZoneNames()
        local options = {}
        local seen = {}

        local function AddZone(info)
            if not info or not info.mapID or seen[info.mapID] or not info.name or info.name == "" then return end

            seen[info.mapID] = true
            options[#options + 1] = { id = info.mapID, name = info.name }
        end

        local mapID = C_Map.GetFallbackWorldMapID()
        local visited = {}

        while mapID and mapID > 0 and not visited[mapID] do
            visited[mapID] = true
            local info = C_Map.GetMapInfo(mapID)
            if not info or not info.parentMapID or info.parentMapID == 0 then break end
            mapID = info.parentMapID
        end

        if mapID and mapID > 0 then
            for _, info in ipairs(C_Map.GetMapChildrenInfo(mapID, Enum.UIMapType.Zone, true) or {}) do
                AddZone(info)
            end
        end

        local currentZone = Dialog_TextToSpeech.GetZoneID()
        local selectedZone = Config.DBGlobal:GetVariable("TextToSpeech_FilterZone")
        if currentZone > 0 then AddZone(C_Map.GetMapInfo(currentZone)) end
        if selectedZone > 0 then AddZone(C_Map.GetMapInfo(selectedZone)) end

        for key in pairs(Config.DBGlobal:GetVariable("TextToSpeech_Overrides") or {}) do
            local zone = type(key) == "string" and tonumber(string.match(key, "^%d+:[023]:(%d+):[01]$"))
            if zone and zone > 0 then
                AddZone(C_Map.GetMapInfo(zone) or { mapID = zone, name = tostring(zone) })
            end
        end

        local names = nil
        names, TTSZones = BuildTTSOptions(options, selectedZone)
        return names
    end
    local function GetTTSProfileTitle(voiceKey)
        local criteria = {}
        local race, gender, zone, emote = Dialog_TextToSpeech.GetSelectedFilters(voiceKey)

        if race > 0 then
            local info = C_CreatureInfo and C_CreatureInfo.GetRaceInfo and C_CreatureInfo.GetRaceInfo(race)
            criteria[#criteria + 1] = info and info.raceName ~= "" and info.raceName or tostring(race)
        end

        if gender == 2 then
            criteria[#criteria + 1] = MALE
        elseif gender == 3 then
            criteria[#criteria + 1] = FEMALE
        end

        if zone > 0 then
            local info = C_Map.GetMapInfo(zone)
            criteria[#criteria + 1] = info and info.name ~= "" and info.name or tostring(zone)
        end

        if emote then
            criteria[#criteria + 1] = L["CONFIG_TTS_EMOTE"]
        end

        return #criteria > 0 and table.concat(criteria, " · ") or L["CONFIG_TTS_DEFAULT"]
    end
    local function GetTTSVoiceNames(voiceKey)
        local names = { L["CONFIG_TTS_SYSTEMVOICE"] }

        for _, voice in ipairs(TextToSpeech.GetVoices()) do
            names[#names + 1] = voice.name
        end

        local voiceID = Dialog_TextToSpeech.GetSelectedValue(voiceKey, "voiceID")
        if voiceID ~= -1 and not TextToSpeech.GetVoice(voiceID) then
            names[#names + 1] = L["CONFIG_TTS_UNAVAILABLEVOICE"]
        end

        return names
    end
    local function GetTTSVoiceIndex(voiceID)
        if voiceID == -1 then return 1 end

        local voices = TextToSpeech.GetVoices()
        for index, voice in ipairs(voices) do
            if voice.voiceID == voiceID then return index + 1 end
        end

        return #voices + 2
    end
    local function GetTTSVoiceID(index, voiceKey)
        if index == 1 then return -1 end

        local voice = TextToSpeech.GetVoices()[index - 1]
        return voice and voice.voiceID or Dialog_TextToSpeech.GetSelectedValue(voiceKey, "voiceID")
    end
    local function FormatPercentage(value) return string.format("%0.0f", value * 100) .. "%" end
    local function FormatSeconds(value) return string.format(L["FORMAT_SECONDS"], value) end
    local function IsKeyboardBindingDevice() return Config.DBGlobal:GetVariable("BindingDevice") == InputHandler.Enum.InputDevices.KBM end
    local function IsTextPlaybackEnabled() return Config.DBGlobal:GetVariable("TextPlayback") end
    local function IsAutoPlaybackDisabled() return not Config.DBGlobal:GetVariable("TextPlayback_Immersive") and not Config.DBGlobal:GetVariable("TextPlayback_Story") end
    local function IsCustomCameraEffects() return GetEffectsValue("CameraEffectsPreset") == env.Enum.CameraEffectsPreset.Custom end
    local function IsTTSEnabled() return Config.DBGlobal:GetVariable("TextToSpeech") end
    local function IsTTSPlayerVoiceEnabled() return IsTTSEnabled() and Config.DBGlobal:GetVariable("TextToSpeech_PlayerVoice") end
    local function TTSVoiceKey(voiceKey, field) return function() return Dialog_TextToSpeech.GetProfileKey(voiceKey, field) end end
    local function TTSVoiceDefault(voiceKey, field) return function() return Dialog_TextToSpeech.GetSelectedValue(voiceKey, field) end end
    local function PlayTTSSample(voiceKey)
        TTSSampleTimer:Stop()
        Dialog_TextToSpeech.PlaySample(voiceKey)
    end
    local function ScheduleTTSSample(widget, voiceKey)
        TTSSampleTimer.elapsed = 0
        TTSSampleTimer:SetAction(function()
            if widget:IsVisible() and IsTTSEnabled() and Config.DBGlobal:GetVariable(voiceKey) then PlayTTSSample(voiceKey) end
        end)
        TTSSampleTimer:Start(0.5)
    end

    Settings_Schema.SCHEMA = {
        {
            widgetName = L["CONFIG_GENERAL"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetName = L["CONFIG_GENERAL_PREFERENCES"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName               = L["CONFIG_GENERAL_PREFERENCES_FONT"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = function()
                                UIFont.CustomFont:RefreshFontList()
                                return UIFont.CustomFont:GetFontNames()
                            end,
                            widgetSelectionMenu_get  = function(value)
                                return UIFont.CustomFont.GetFontIndexForPath(value)
                            end,
                            widgetSelectionMenu_set  = function(index)
                                return UIFont.CustomFont.GetFontPathForIndex(index)
                            end,
                            key                      = "fontPath"
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_GENERAL_OTHER"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName        = nil,
                            widgetType        = Settings_Enum.WidgetType.Button,
                            widgetButton_text = L["CONFIG_GENERAL_OTHER_RESETBUTTON"],
                            set               = function() SettingsPrompt:Open(RESET_PROMPT) end
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_DIALOGUE"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                    widgetTransparent        = true,
                    widgetSelectionMenu_data = MODE_NAMES,
                    widgetSelectionMenu_set  = function(index)
                        Modes_ModeHandler.SetMode(index)
                        return Modes_ModeHandler.GetMode()
                    end,
                    key                      = "ActiveMode"
                },
                {
                    widgetName = L["CONFIG_DIALOGUE_PREFERENCES"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_DIALOGUE_PREFERENCES_FORCEGOSSIP"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "ForceGossip"
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_PREFERENCES_SHOWQUESTLEVEL"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "ShowQuestLevel"
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_PREFERENCES_SHOWQUESTPREVIEWTOOLTIP"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "ShowQuestPreviewTooltip"
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK_USE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextPlayback"
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK_CLASSIC"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextPlayback_Classic",
                            indent     = 1,
                            showWhen   = IsTextPlaybackEnabled
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK_IMMERSIVE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextPlayback_Immersive",
                            indent     = 1,
                            showWhen   = IsTextPlaybackEnabled
                        },
                        {
                            widgetName                     = L["CONFIG_DIALOGUE_TEXTPLAYBACK_CONTENTPREVIEWALPHA"],
                            widgetType                     = Settings_Enum.WidgetType.Range,
                            widgetRange_min                = 0,
                            widgetRange_max                = 1,
                            widgetRange_step               = 0.05,
                            widgetRange_textFormattingFunc = FormatPercentage,
                            key                            = "TextPlayback_ContentPreviewAlpha",
                            indent                         = 2,
                            showWhen                       = function() return IsTextPlaybackEnabled() and Config.DBGlobal:GetVariable("TextPlayback_Immersive") end
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK_STORY"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextPlayback_Story",
                            indent     = 1,
                            showWhen   = IsTextPlaybackEnabled
                        },
                        {
                            widgetName                     = L["CONFIG_DIALOGUE_TEXTPLAYBACK_SPEED"],
                            widgetType                     = Settings_Enum.WidgetType.Range,
                            widgetRange_min                = 0.5,
                            widgetRange_max                = 2,
                            widgetRange_step               = 0.1,
                            widgetRange_textFormattingFunc = FormatPercentage,
                            key                            = "TextPlayback_Speed",
                            indent                         = 1,
                            showWhen                       = IsTextPlaybackEnabled
                        },
                        {
                            widgetName = L["CONFIG_DIALOGUE_TEXTPLAYBACK_PUNCTUATIONPAUSING"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextPlayback_PunctuationPausing",
                            indent     = 1,
                            showWhen   = IsTextPlaybackEnabled
                        },
                        {
                            widgetName  = L["CONFIG_DIALOGUE_TEXTPLAYBACK_AUTOPROGRESS"],
                            widgetType  = Settings_Enum.WidgetType.CheckButton,
                            key         = "TextPlayback_AutoProgress",
                            indent      = 1,
                            disableWhen = IsAutoPlaybackDisabled,
                            showWhen    = IsTextPlaybackEnabled
                        },
                        {
                            widgetName                     = L["CONFIG_DIALOGUE_TEXTPLAYBACK_AUTOPROGRESSDELAY"],
                            widgetType                     = Settings_Enum.WidgetType.Range,
                            widgetRange_min                = 0,
                            widgetRange_max                = 5,
                            widgetRange_step               = 0.5,
                            widgetRange_textFormattingFunc = FormatSeconds,
                            key                            = "TextPlayback_AutoProgressDelay",
                            indent                         = 2,
                            disableWhen                    = IsAutoPlaybackDisabled,
                            showWhen                       = function() return IsTextPlaybackEnabled() and Config.DBGlobal:GetVariable("TextPlayback_AutoProgress") end
                        },
                        {
                            widgetName        = L["CONFIG_DIALOGUE_TEXTPLAYBACK_AUTOCLOSE"],
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONFIG_DIALOGUE_TEXTPLAYBACK_AUTOCLOSE_DESCRIPTION"] },
                            widgetType        = Settings_Enum.WidgetType.CheckButton,
                            key               = "TextPlayback_AutoClose",
                            indent            = 1,
                            disableWhen       = IsAutoPlaybackDisabled,
                            showWhen          = IsTextPlaybackEnabled
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_DIALOGUE_FRAME"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_DIALOGUE_RIGHTCLICKTOCLOSE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "RightClickToClose"
                        },
                        {
                            widgetName        = L["CONFIG_DIALOGUE_CLOSETOPREVIOUSPAGE"],
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONFIG_DIALOGUE_CLOSETOPREVIOUSPAGE_DESCRIPTION"] },
                            widgetType        = Settings_Enum.WidgetType.CheckButton,
                            key               = "CloseToPreviousPage"
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_DIALOGUE_IMMERSIVE"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    showWhen   = function() return Config.DBGlobal:GetVariable("ActiveMode") == env.Enum.Mode.Immersive end,
                    children   = {
                        {
                            widgetName        = L["CONFIG_DIALOGUE_IMMERSIVE_SPLITPARAGRAPHS"],
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONFIG_DIALOGUE_IMMERSIVE_SPLITPARAGRAPHS_DESCRIPTION"] },
                            widgetType        = Settings_Enum.WidgetType.CheckButton,
                            key               = "Immersive_SplitParagraphs"
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_EFFECTS"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetName = L["CONFIG_EFFECTS"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName               = L["DIALOG_SETTINGS_MODE"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = MODE_NAMES,
                            key                      = "EffectsMode",
                            defaultValue             = Modes_ModeHandler.GetMode
                        },
                        {
                            widgetName               = function() return MODE_NAMES[GetEffectsMode()] end,
                            widgetType               = Settings_Enum.WidgetType.Container,
                            widgetContainer_isNested = true,
                            children                 = {
                                {
                                    widgetName = L["CONFIG_EFFECTS_HIDEUI"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("HideUI")
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_HIDEUI_SHOWEXPERIENCEBAR"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("HideUI_ShowExperienceBar"),
                                    indent     = 1,
                                    showWhen   = function() return GetEffectsValue("HideUI") end
                                },
                                {
                                    widgetName               = L["CONFIG_EFFECTS_CAMERA"],
                                    widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                                    widgetSelectionMenu_data = {
                                        L["CONFIG_EFFECTS_CAMERA_NONE"],
                                        L["CONFIG_EFFECTS_CAMERA_CINEMATIC"],
                                        L["CONFIG_EFFECTS_CAMERA_FULL"],
                                        L["CONFIG_EFFECTS_CAMERA_BALANCED"],
                                        L["CONFIG_EFFECTS_CAMERA_CUSTOM"]
                                    },
                                    key                      = EffectsKey("CameraEffectsPreset")
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_ZOOM"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_ZoomEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 0,
                                    widgetRange_max  = 39,
                                    widgetRange_step = 1,
                                    key              = EffectsKey("CameraEffects_Zoom"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_ZoomEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_PITCHLIMIT"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_PitchLimitEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 0,
                                    widgetRange_max  = 88,
                                    widgetRange_step = 1,
                                    key              = EffectsKey("CameraEffects_PitchLimit"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_PitchLimitEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_FOV"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_FovEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 50,
                                    widgetRange_max  = 90,
                                    widgetRange_step = 1,
                                    key              = EffectsKey("CameraEffects_Fov"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_FovEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_PAN"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_PanEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = -1,
                                    widgetRange_max  = 1,
                                    widgetRange_step = 0.05,
                                    key              = EffectsKey("CameraEffects_Pan"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_PanEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_SHOULDEROFFSET"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_ShoulderOffsetEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = -10,
                                    widgetRange_max  = 10,
                                    widgetRange_step = 0.1,
                                    key              = EffectsKey("CameraEffects_ShoulderOffset"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_ShoulderOffsetEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_HEADMOVEMENTSTRENGTH"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_HeadMovementStrengthEnabled"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 0,
                                    widgetRange_max  = 1,
                                    widgetRange_step = 0.05,
                                    key              = EffectsKey("CameraEffects_HeadMovementStrength"),
                                    indent           = 2,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_HeadMovementStrengthEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_FOCUSINTERACTTARGET"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_FocusInteractTarget"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_FOCUSINTERACTTARGETPITCHSTRENGTH"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_FocusInteractTargetPitchStrengthEnabled"),
                                    indent     = 2,
                                    showWhen   = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_FocusInteractTarget") end
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 0,
                                    widgetRange_max  = 1,
                                    widgetRange_step = 0.05,
                                    key              = EffectsKey("CameraEffects_FocusInteractTargetPitchStrength"),
                                    indent           = 3,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_FocusInteractTarget") and GetEffectsValue("CameraEffects_FocusInteractTargetPitchStrengthEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_FOCUSINTERACTTARGETYAWSTRENGTH"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_FocusInteractTargetYawStrengthEnabled"),
                                    indent     = 2,
                                    showWhen   = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_FocusInteractTarget") end
                                },
                                {
                                    widgetName       = L["CONFIG_EFFECTS_CAMERA_VALUE"],
                                    widgetType       = Settings_Enum.WidgetType.Range,
                                    widgetRange_min  = 0,
                                    widgetRange_max  = 1,
                                    widgetRange_step = 0.05,
                                    key              = EffectsKey("CameraEffects_FocusInteractTargetYawStrength"),
                                    indent           = 3,
                                    showWhen        = function() return IsCustomCameraEffects() and GetEffectsValue("CameraEffects_FocusInteractTarget") and GetEffectsValue("CameraEffects_FocusInteractTargetYawStrengthEnabled") end
                                },
                                {
                                    widgetName = L["CONFIG_EFFECTS_CAMERA_SHOWVIGNETTE"],
                                    widgetType = Settings_Enum.WidgetType.CheckButton,
                                    key        = EffectsKey("CameraEffects_ShowVignette"),
                                    indent     = 1,
                                    showWhen   = IsCustomCameraEffects
                                },
                                {
                                    widgetType                  = Settings_Enum.WidgetType.Button,
                                    widgetButton_text           = L["CONFIG_EFFECTS_CAMERA_RESET"],
                                    widgetButton_refreshOnClick = true,
                                    set                         = HandleCameraEffectsReset,
                                    indent                      = 1,
                                    showWhen                    = IsCustomCameraEffects
                                }
                            }
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_TTS"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetName = L["CONFIG_TTS_PLAYBACK"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_TTS_USE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextToSpeech"
                        },
                        {
                            widgetName = L["CONFIG_TTS_AUTOPLAY"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextToSpeech_Autoplay",
                            indent     = 1,
                            showWhen   = IsTTSEnabled
                        },
                        {
                            widgetName = L["CONFIG_TTS_AUDIODUCKING"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextToSpeech_AudioDucking",
                            indent     = 1,
                            showWhen   = IsTTSEnabled
                        },
                        {
                            widgetName = L["CONFIG_TTS_NOVOICES"],
                            widgetType = Settings_Enum.WidgetType.Text,
                            showWhen   = function() return not TextToSpeech.IsAvailable() end
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_TTS_PLAYERVOICE"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    showWhen   = IsTTSEnabled,
                    children   = {
                        {
                            widgetName = L["CONFIG_TTS_PLAYERVOICE_USE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextToSpeech_PlayerVoice"
                        },
                        {
                            widgetName               = L["CONFIG_TTS_RACE"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = function()
                                local names = nil
                                names, TTSPlayerRaces = GetTTSRaceOptions("TextToSpeech_PlayerVoice")
                                return names
                            end,
                            widgetSelectionMenu_get  = function(value) return GetTTSOptionIndex(TTSPlayerRaces, value) end,
                            widgetSelectionMenu_set  = function(index) return TTSPlayerRaces[index] end,
                            key                      = "TextToSpeech_PlayerVoice_FilterRace",
                            showWhen                 = IsTTSPlayerVoiceEnabled
                        },
                        {
                            widgetName               = L["CONFIG_TTS_GENDER"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = { L["CONFIG_TTS_ANY"], MALE, FEMALE },
                            widgetSelectionMenu_get  = function(value) return GetTTSOptionIndex(TTSGenders, value) end,
                            widgetSelectionMenu_set  = function(index) return TTSGenders[index] end,
                            key                      = "TextToSpeech_PlayerVoice_FilterGender",
                            showWhen                 = IsTTSPlayerVoiceEnabled
                        },
                        {
                            widgetName               = function() return GetTTSProfileTitle("TextToSpeech_PlayerVoice") end,
                            widgetType               = Settings_Enum.WidgetType.Container,
                            widgetContainer_isNested = true,
                            showWhen                 = IsTTSPlayerVoiceEnabled,
                            children                 = {
                                {
                                    widgetName               = L["CONFIG_TTS_VOICE"],
                                    widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                                    widgetSelectionMenu_data = function() return GetTTSVoiceNames("TextToSpeech_PlayerVoice") end,
                                    widgetSelectionMenu_get  = GetTTSVoiceIndex,
                                    widgetSelectionMenu_set  = function(index) return GetTTSVoiceID(index, "TextToSpeech_PlayerVoice") end,
                                    key                      = TTSVoiceKey("TextToSpeech_PlayerVoice", "voiceID"),
                                    defaultValue             = TTSVoiceDefault("TextToSpeech_PlayerVoice", "voiceID"),
                                    set                      = function() PlayTTSSample("TextToSpeech_PlayerVoice") end,
                                    disableWhen              = function() return not TextToSpeech.IsAvailable() end
                                },
                                {
                                    widgetName                     = L["CONFIG_TTS_SPEED"],
                                    widgetType                     = Settings_Enum.WidgetType.Range,
                                    widgetRange_min                = TEXTTOSPEECH_RATE_MIN or -10,
                                    widgetRange_max                = TEXTTOSPEECH_RATE_MAX or 10,
                                    widgetRange_step               = 1,
                                    widgetRange_textFormattingFunc = function(value) return value == 0 and L["CONFIG_TTS_SPEED_NORMAL"] or value end,
                                    key                            = TTSVoiceKey("TextToSpeech_PlayerVoice", "rate"),
                                    defaultValue                   = TTSVoiceDefault("TextToSpeech_PlayerVoice", "rate"),
                                    set                            = function(widget) ScheduleTTSSample(widget, "TextToSpeech_PlayerVoice") end
                                },
                                {
                                    widgetName                 = L["CONFIG_TTS_VOLUME"],
                                    widgetType                 = Settings_Enum.WidgetType.Range,
                                    widgetRange_min            = 0,
                                    widgetRange_max            = 100,
                                    widgetRange_step           = 1,
                                    widgetRange_textFormatting = "%s%%",
                                    key                        = TTSVoiceKey("TextToSpeech_PlayerVoice", "volume"),
                                    defaultValue               = TTSVoiceDefault("TextToSpeech_PlayerVoice", "volume"),
                                    set                        = function(widget) ScheduleTTSSample(widget, "TextToSpeech_PlayerVoice") end
                                },
                                {
                                    widgetType                  = Settings_Enum.WidgetType.Button,
                                    widgetButton_text           = L["CONFIG_TTS_RESETVOICE"],
                                    widgetButton_refreshOnClick = true,
                                    set                         = function() Dialog_TextToSpeech.ResetProfile("TextToSpeech_PlayerVoice") end
                                }
                            }
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_TTS_DIALOGUEVOICE"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    showWhen   = IsTTSEnabled,
                    children   = {
                        {
                            widgetName               = L["CONFIG_TTS_RACE"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = function()
                                local names = nil
                                names, TTSDialogueRaces = GetTTSRaceOptions("TextToSpeech")
                                return names
                            end,
                            widgetSelectionMenu_get  = function(value) return GetTTSOptionIndex(TTSDialogueRaces, value) end,
                            widgetSelectionMenu_set  = function(index) return TTSDialogueRaces[index] end,
                            key                      = "TextToSpeech_FilterRace",
                            showWhen                 = IsTTSEnabled
                        },
                        {
                            widgetName               = L["CONFIG_TTS_GENDER"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = { L["CONFIG_TTS_ANY"], MALE, FEMALE },
                            widgetSelectionMenu_get  = function(value) return GetTTSOptionIndex(TTSGenders, value) end,
                            widgetSelectionMenu_set  = function(index) return TTSGenders[index] end,
                            key                      = "TextToSpeech_FilterGender",
                            showWhen                 = IsTTSEnabled
                        },
                        {
                            widgetName               = L["CONFIG_TTS_ZONE"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = GetTTSZoneNames,
                            widgetSelectionMenu_get  = function(value) return GetTTSOptionIndex(TTSZones, value) end,
                            widgetSelectionMenu_set  = function(index) return TTSZones[index] end,
                            key                      = "TextToSpeech_FilterZone"
                        },
                        {
                            widgetName = L["CONFIG_TTS_EMOTE"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "TextToSpeech_FilterEmote"
                        },
                        {
                            widgetName               = function() return GetTTSProfileTitle("TextToSpeech") end,
                            widgetType               = Settings_Enum.WidgetType.Container,
                            widgetContainer_isNested = true,
                            showWhen                 = IsTTSEnabled,
                            children                 = {
                                {
                                    widgetName               = L["CONFIG_TTS_VOICE"],
                                    widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                                    widgetSelectionMenu_data = function() return GetTTSVoiceNames("TextToSpeech") end,
                                    widgetSelectionMenu_get  = GetTTSVoiceIndex,
                                    widgetSelectionMenu_set  = function(index) return GetTTSVoiceID(index, "TextToSpeech") end,
                                    key                      = TTSVoiceKey("TextToSpeech", "voiceID"),
                                    defaultValue             = TTSVoiceDefault("TextToSpeech", "voiceID"),
                                    set                      = function() PlayTTSSample("TextToSpeech") end,
                                    disableWhen              = function() return not TextToSpeech.IsAvailable() end
                                },
                                {
                                    widgetName                     = L["CONFIG_TTS_SPEED"],
                                    widgetType                     = Settings_Enum.WidgetType.Range,
                                    widgetRange_min                = TEXTTOSPEECH_RATE_MIN or -10,
                                    widgetRange_max                = TEXTTOSPEECH_RATE_MAX or 10,
                                    widgetRange_step               = 1,
                                    widgetRange_textFormattingFunc = function(value) return value == 0 and L["CONFIG_TTS_SPEED_NORMAL"] or value end,
                                    key                            = TTSVoiceKey("TextToSpeech", "rate"),
                                    defaultValue                   = TTSVoiceDefault("TextToSpeech", "rate"),
                                    set                            = function(widget) ScheduleTTSSample(widget, "TextToSpeech") end
                                },
                                {
                                    widgetName                 = L["CONFIG_TTS_VOLUME"],
                                    widgetType                 = Settings_Enum.WidgetType.Range,
                                    widgetRange_min            = 0,
                                    widgetRange_max            = 100,
                                    widgetRange_step           = 1,
                                    widgetRange_textFormatting = "%s%%",
                                    key                        = TTSVoiceKey("TextToSpeech", "volume"),
                                    defaultValue               = TTSVoiceDefault("TextToSpeech", "volume"),
                                    set                        = function(widget) ScheduleTTSSample(widget, "TextToSpeech") end
                                },
                                {
                                    widgetType                  = Settings_Enum.WidgetType.Button,
                                    widgetButton_text           = L["CONFIG_TTS_RESETVOICE"],
                                    widgetButton_refreshOnClick = true,
                                    set                         = function() Dialog_TextToSpeech.ResetProfile("TextToSpeech") end
                                }
                            }
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_KEYBINDINGS"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                    widgetTransparent        = true,
                    widgetSelectionMenu_data = {
                        L["CONFIG_KEYBINDINGS_DEVICE_KBM"],
                        L["CONFIG_KEYBINDINGS_DEVICE_GAMEPAD"]
                    },
                    key                      = "BindingDevice"
                },
                {
                    widgetName = L["CONFIG_KEYBINDINGS_ACTIONS"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_CONFIRM"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.Confirm,
                            disableWhen                = function() return Config.DBGlobal:GetVariable("ConfirmUseInteractKey") end
                        },
                        {
                            widgetName = L["CONFIG_KEYBINDINGS_CONFIRM_USEINTERACTKEY"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "ConfirmUseInteractKey",
                            indent     = 1
                        },
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_CLOSE"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.Close
                        },
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_SCROLLDOWN"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.ScrollDown
                        },
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_SCROLLUP"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.ScrollUp
                        },
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_PREVIOUSDIALOG"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.PreviousDialog
                        },
                        {
                            widgetName                 = L["CONFIG_KEYBINDINGS_NEXTDIALOG"],
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.NextDialog
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 1),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption1,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 2),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption2,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 3),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption3,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 4),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption4,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 5),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption5,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 6),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption6,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 7),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption7,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 8),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption8,
                            showWhen                   = IsKeyboardBindingDevice
                        },
                        {
                            widgetName                 = string.format(L["CONFIG_KEYBINDINGS_SELECTOPTION"], 9),
                            widgetType                 = Settings_Enum.WidgetType.BindingButton,
                            widgetBindingButton_action = env.Enum.Actions.SelectOption9,
                            showWhen                   = IsKeyboardBindingDevice
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_APPEARANCE"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetName = L["CONFIG_APPEARANCE_POSITION"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_APPEARANCE_POSITION_LOCKFRAMEPOSITIONS"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "LockFramePositions"
                        },
                        {
                            widgetName        = nil,
                            widgetType        = Settings_Enum.WidgetType.Button,
                            widgetButton_text = L["CONFIG_APPEARANCE_POSITION_RESTOREPOSITIONS"],
                            set               = function() SettingsPrompt:Open(RESTORE_POSITIONS_PROMPT) end
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_APPEARANCE_DIALOG"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName               = L["CONFIG_APPEARANCE_DIALOG_THEME"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = {
                                L["CONFIG_APPEARANCE_DIALOG_THEME_LIGHT"],
                                L["CONFIG_APPEARANCE_DIALOG_THEME_DARK"]
                            },
                            key                      = "Theme"
                        },
                        {
                            widgetName               = L["CONFIG_APPEARANCE_DIALOG_FRAMETHEME"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = {
                                L["CONFIG_APPEARANCE_DIALOG_FRAMETHEME_DEFAULT"],
                                L["CONFIG_APPEARANCE_DIALOG_FRAMETHEME_FOREVER"]
                            },
                            key                      = "FrameTheme"
                        },
                        {
                            widgetName                     = L["CONFIG_APPEARANCE_DIALOG_FONTSIZE"],
                            widgetType                     = Settings_Enum.WidgetType.Range,
                            widgetRange_min                = 0.8,
                            widgetRange_max                = 1.2,
                            widgetRange_step               = 0.1,
                            widgetRange_textFormattingFunc = FormatPercentage,
                            key                            = "DialogFontSizeOffset"
                        }
                    }
                },
                {
                    widgetName = L["CONFIG_APPEARANCE_IMMERSIVE"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    showWhen   = function() return Config.DBGlobal:GetVariable("ActiveMode") == env.Enum.Mode.Immersive end,
                    children   = {
                        {
                            widgetName               = L["CONFIG_APPEARANCE_IMMERSIVE_OPTIONSTYLE"],
                            widgetType               = Settings_Enum.WidgetType.SelectionMenu,
                            widgetSelectionMenu_data = {
                                L["CONFIG_APPEARANCE_IMMERSIVE_OPTIONSTYLE_DIALOGFRAME"],
                                L["CONFIG_APPEARANCE_IMMERSIVE_OPTIONSTYLE_STANDALONE"]
                            },
                            key                      = "ImmersiveOptionsBoxStyle"
                        },
                        {
                            widgetName                     = L["CONFIG_APPEARANCE_IMMERSIVE_FONTSIZE"],
                            widgetType                     = Settings_Enum.WidgetType.Range,
                            widgetRange_min                = 0.8,
                            widgetRange_max                = 1.2,
                            widgetRange_step               = 0.1,
                            widgetRange_textFormattingFunc = FormatPercentage,
                            key                            = "ChatBubbleFontSizeOffset"
                        }
                    }
                }
            }
        },
        {
            widgetName = L["CONFIG_AUDIO"],
            widgetType = Settings_Enum.WidgetType.Tab,
            children   = {
                {
                    widgetName = L["CONFIG_AUDIO_GENERAL"],
                    widgetType = Settings_Enum.WidgetType.Container,
                    children   = {
                        {
                            widgetName = L["CONFIG_AUDIO_GENERAL_ENABLEGLOBALAUDIO"],
                            widgetType = Settings_Enum.WidgetType.CheckButton,
                            key        = "AudioGlobal"
                        }
                    }
                }
            }
        },
        {
            widgetName         = L["CONFIG_ABOUT"],
            widgetType         = Settings_Enum.WidgetType.Tab,
            widgetTab_isFooter = true,
            children           = {
                {
                    widgetName       = L["CONFIG_ABOUT"],
                    widgetType       = Settings_Enum.WidgetType.Title,
                    widgetTitle_info = Settings_Define.TitleInfo{ imagePath = env.ICON_ALT, text = env.NAME, subtext = env.VERSION_STRING }
                },
                {
                    widgetName        = L["CONFIG_ABOUT_CONTRIBUTORS"],
                    widgetType        = Settings_Enum.WidgetType.Container,
                    widgetTransparent = true,
                    children          = {
                        {
                            widgetName        = L["CONTRIBUTORS_ZAMESTOTV"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONTRIBUTORS_ZAMESTOTV_DESCRIPTION"] },
                            widgetTransparent = true
                        },
                        {
                            widgetName        = L["CONTRIBUTORS_CRAZYYOUNGS"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONTRIBUTORS_CRAZYYOUNGS_DESCRIPTION"] },
                            widgetTransparent = true
                        },
                        {
                            widgetName        = L["CONTRIBUTORS_BRAINC3LL"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONTRIBUTORS_BRAINC3LL_DESCRIPTION"] },
                            widgetTransparent = true
                        },
                        {
                            widgetName        = L["CONTRIBUTORS_CATHTAIL"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONTRIBUTORS_CATHTAIL_DESCRIPTION"] },
                            widgetTransparent = true
                        },
                        {
                            widgetName        = L["CONTRIBUTORS_LANJIAN625"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetDescription = Settings_Define.Descriptor{ description = L["CONTRIBUTORS_LANJIAN625_DESCRIPTION"] },
                            widgetTransparent = true
                        }
                    }
                },
                {
                    widgetName        = L["CONFIG_ABOUT_DEVELOPER"],
                    widgetType        = Settings_Enum.WidgetType.Container,
                    widgetTransparent = true,
                    children          = {
                        {
                            widgetName        = L["CONFIG_ABOUT_DEVELOPER_ADAPTIVEX"],
                            widgetType        = Settings_Enum.WidgetType.Text,
                            widgetTransparent = true
                        }
                    }
                }
            }
        }
    }
end
