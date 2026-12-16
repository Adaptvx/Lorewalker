local env = select(2, ...)
local Config = env.Config
local CallbackRegistry = env.modules:Import("packages\\callback-registry")
local CVarUtil = env.modules:Import("packages\\cvar-util")
local UIAnim = env.modules:Import("packages\\ui-anim")
local WoWClient = env.modules:Import("packages\\wow-client")
local Tooltip = env.modules:Import("@\\Tooltip")
local ControlCenter_ContextIcon = env.modules:Await("@\\Dialog\\ControlCenter\\ContextIcon")
local HideUI = env.modules:New("@\\HideUI")

local UIParent = UIParent
local WorldFrame = WorldFrame
local EventRegistry = EventRegistry
local UIModeUtil = UIModeUtil
local InCombatLockdown = InCombatLockdown
local SetUnitCursorTexture = SetUnitCursorTexture
local UnitExists = UnitExists
local GetGossipOptions = C_GossipInfo.GetOptions
local ipairs = ipairs


local PLAYER_NAME_CVAR = "UnitNameOwn"
local PLAYER_NAME_TEMPORARY_TYPE = CVarUtil.Enum.TemporaryType.ManualOrLogout
local playerNameWasShown = false

local UI_MODE_ROLESET_BLOCKLIST = {
    "unitFrames",
    "actionBars",
    "statusBars",
    "buffs",
    "cooldownViewers",
    "extraAbilities",
    "minimap",
    "objectives",
    "widgets",
    "chat",
    "bags",
    "microMenu",
    "arenaFrames",
    "encounterUI",
    "pvp"
}
if WoWClient.IS_RETAIL then
    UIModeUtil.RegisterMode("Lorewalker.HideUI", { rolesetBlocklist = UI_MODE_ROLESET_BLOCKLIST })
end


HideUI.FadeDuration = 0.2
HideUI.fadeOutPlayback = false
HideUI.isHidden = false


HideUI.AnimGroup = UIAnim.New()
do
    local FadeIn = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(HideUI.FadeDuration):from(0):to(1)
    HideUI.AnimGroup:State("FADE_IN", function(frame)
        FadeIn:Play(frame)
    end)

    local FadeOut = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(HideUI.FadeDuration):to(0)
    HideUI.AnimGroup:State("FADE_OUT", function(frame)
        FadeOut:Play(frame)
    end)
end

local function HideUIParent()
    if WoWClient.IS_RETAIL then
        UIModeUtil.SetModeActive("Lorewalker.HideUI", true)
        UIParent:SetAlpha(0)
    else
        UIParent:SetAlpha(1)
        UIParent:Hide()
    end
end

local function ShowUIParent(applyAlpha)
    if applyAlpha or applyAlpha == nil then
        UIParent:SetAlpha(1)
    end

    if WoWClient.IS_RETAIL then
        UIModeUtil.SetModeActive("Lorewalker.HideUI", false)
    else
        UIParent:Show()
    end

    if playerNameWasShown then
        CVarUtil.SetCVar(PLAYER_NAME_CVAR, 1, CVarUtil.Enum.TemporaryType.Permanent)
        CVarUtil.RemoveFromTemporaryList(PLAYER_NAME_TEMPORARY_TYPE, PLAYER_NAME_CVAR)
        playerNameWasShown = false
    end

    HideUI.isHidden = false
    CallbackRegistry.Trigger("HideUI.VisibilityChanged", false)
end

local function OnUIParentHidden()
    ShowUIParent()
end

if WoWClient.IS_RETAIL then
    EventRegistry:RegisterCallback("UI.TopLevelParentHidden", OnUIParentHidden, HideUI)
end

function HideUI.FadeOut(instant)
    HideUI.AnimGroup:Stop(UIParent)

    Tooltip.Modify()

    if not playerNameWasShown and CVarUtil.GetCVar(PLAYER_NAME_CVAR) == "1" then
        CVarUtil.SetCVar(PLAYER_NAME_CVAR, 0, PLAYER_NAME_TEMPORARY_TYPE)
        playerNameWasShown = true
    end

    HideUI.isHidden = true
    CallbackRegistry.Trigger("HideUI.VisibilityChanged", true)

    if instant then
        HideUIParent()
        HideUI.fadeOutPlayback = false
    else
        HideUI.fadeOutPlayback = true
        HideUI.AnimGroup:Play(UIParent, "FADE_OUT"):onFinish(function()
            HideUIParent()
            HideUI.fadeOutPlayback = false
        end)
    end
end

function HideUI.FadeIn(instant)
    if WoWClient.IS_CLASSIC_ALL and UIParent:IsShown() and not HideUI.fadeOutPlayback then
        instant = true
    end

    HideUI.AnimGroup:Stop(UIParent)
    HideUI.fadeOutPlayback = false

    ShowUIParent(instant)
    Tooltip.Restore()

    if not instant then
        UIParent:SetAlpha(0)
        HideUI.AnimGroup:Play(UIParent, "FADE_IN")
    end
end

local isSessionActive = false
local hideUIForSession = false
local hideUIForCinematic = false
local showUIForGossipOption = false
local InteractTypeTexture = CreateFrame("Frame"):CreateTexture()

function HideUI.OnSelectGossipOption(_, optionKey)
    if not hideUIForSession or hideUIForCinematic or InCombatLockdown() then return end

    local gossipIcon = nil
    for _, gossipOption in ipairs(GetGossipOptions()) do
        if gossipOption.orderIndex == optionKey then
            gossipIcon = gossipOption.icon
            break
        end
    end

    if not gossipIcon or gossipIcon == ControlCenter_ContextIcon.GossipIcon then
        if not UnitExists("npc") then return end

        SetUnitCursorTexture(InteractTypeTexture, "npc")
        local interactType = InteractTypeTexture:GetTexture()
        if interactType ~= "Cursor Trainer" and interactType ~= "Cursor Crosshair_Trainer_64" then return end
    end

    showUIForGossipOption = true
    HideUI.FadeIn(true)
end

function HideUI.OnShowGossip()
    if not showUIForGossipOption then return end
    showUIForGossipOption = false

    if hideUIForSession and not hideUIForCinematic and not InCombatLockdown() then
        HideUI.FadeOut(true)
    end
end

function HideUI.ShowForDressUp()
    if not hideUIForSession then return end

    hideUIForSession = false
    HideUI.FadeIn(true)
end

local function UpdateHideUIForSession()
    local shouldHide = Config.GetEffectsVariable("HideUI") and not InCombatLockdown()
    if shouldHide == hideUIForSession then return end

    hideUIForSession = shouldHide
    if hideUIForSession then
        if not showUIForGossipOption then HideUI.FadeOut() end
    elseif HideUI.isHidden then
        HideUI.FadeIn()
    end
end

function HideUI.OnSessionBegin()
    if isSessionActive then return end
    isSessionActive = true

    WorldFrame:SetAlpha(0)

    UpdateHideUIForSession()
end

function HideUI.OnSessionEnd()
    if not isSessionActive then return end
    isSessionActive = false
    showUIForGossipOption = false

    WorldFrame:SetAlpha(1)

    if hideUIForSession then
        hideUIForSession = false
        if not hideUIForCinematic then
            HideUI.FadeIn()
        end
    end
end

function HideUI.OnCinematicBegin()
    if not hideUIForSession then return end

    hideUIForCinematic = true
    HideUI.FadeOut(true)
    Tooltip.Restore()
end

function HideUI.OnCinematicEnd()
    if not hideUIForCinematic then return end
    hideUIForCinematic = false

    if not isSessionActive then
        HideUI.FadeIn()
    end
end

function HideUI.OnCombatBegin()
    if not isSessionActive then return end

    WorldFrame:SetAlpha(1)

    if hideUIForSession then
        HideUI.FadeIn(true)
    end
end

CallbackRegistry.Add("ControlCenter.SelectGossipOption", HideUI.OnSelectGossipOption)
CallbackRegistry.Add("ControlCenter.ShowGossip", HideUI.OnShowGossip)
CallbackRegistry.Add("ControlCenter.SessionBegin", HideUI.OnSessionBegin)
CallbackRegistry.Add("ControlCenter.SessionEnd", HideUI.OnSessionEnd)
CallbackRegistry.Add("ControlCenter.ModeChanged", function()
    if isSessionActive and not hideUIForCinematic then UpdateHideUIForSession() end
end)
CallbackRegistry.Add("ControlCenter.CinematicBegin", HideUI.OnCinematicBegin)
CallbackRegistry.Add("ControlCenter.CinematicEnd", HideUI.OnCinematicEnd)
CallbackRegistry.Add("ControlCenter.CombatBegin", HideUI.OnCombatBegin)
