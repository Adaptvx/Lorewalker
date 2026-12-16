local env = select(2, ...)
local Config = env.Config
local L = env.L
local CallbackRegistry = env.modules:Import("packages\\callback-registry")
local Sound = env.modules:Import("packages\\sound")
local UICSharedMixin = env.modules:Import("packages\\uic-sharedmixin")
local InputHandler = env.modules:Import("packages\\input-handler")
local Dialog_Preload = env.modules:Import("@\\Dialog\\Preload")
local SharedUtil = env.modules:Import("@\\Dialog\\SharedUtil")
local ControlCenter_Preload = env.modules:Import("@\\Dialog\\ControlCenter\\Preload")
local ControlCenter_DataProvider = env.modules:Import("@\\Dialog\\ControlCenter\\DataProvider")
local ControlCenter = env.modules:Import("@\\Dialog\\ControlCenter")
local Dialog_TextToSpeech = env.modules:Import("@\\Dialog\\TextToSpeech")
local DialogFrame = env.modules:Await("@\\Dialog\\DialogFrame")
local GossipOptionBase = env.modules:New("@\\Dialog\\DialogFrame\\Widgets\\GossipOptionBase")

local CreateFromMixins = CreateFromMixins
local format = string.format

do -- Option
    local CONTENT_Y = 0
    local CONTENT_Y_HIGHLIGHTED = 0
    local CONTENT_Y_PUSHED = -1
    local ALPHA_ENABLED = 1
    local ALPHA_DISABLED = 0.5

    local OptionMixin = CreateFromMixins(UICSharedMixin.ButtonMixin)
    GossipOptionBase.OptionMixin = OptionMixin

    function OptionMixin:OnLoad()
        self.optionType = nil
        self.optionKey = nil
        self.questInfo = nil
        self:SetSublabelText(nil)

        self:InitButton()
        self:RegisterMouseEvents()
        self:HookScript("OnEnter", self.Option_OnEnter)
        self:HookScript("OnLeave", self.Option_OnLeave)
        self:HookScript("OnHide", self.Option_OnLeave)
        self:HookButtonStateChange(self.UpdateAnimation)
        self:HookEnableChange(self.UpdateAnimation)
        self:HookClick(self.OnClick)
        CallbackRegistry.Add("Dialog.PlayerVoiceChanged", function(_, optionType, optionKey)
            if self.optionType == optionType and self.optionKey == optionKey then self:UpdateButtonState() end
        end)
        self:UpdateAnimation()
    end

    function OptionMixin:IsPushed()
        return UICSharedMixin.ButtonMixin.IsPushed(self) or (self.optionType ~= nil and Dialog_TextToSpeech.IsPlayerVoicePlaying(self.optionType, self.optionKey))
    end

    function OptionMixin:OnClick()
        self:Option_OnLeave()
        DialogFrame.RequestGossipOptionSelection(self.optionType, self.optionKey)
        self:PlayInteractSound()
    end

    function OptionMixin:Option_OnEnter()
        local questInfo = self.questInfo
        if not questInfo or not self:IsEnabled() or not Config.DBGlobal:GetVariable("ShowQuestPreviewTooltip") then return end

        ControlCenter_DataProvider.RequestQuestPreviewData(questInfo.questID)

        if LWOptionsBox:IsActive() then
            GameTooltip_SetDefaultAnchor(GameTooltip, self)
        else
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        end
        self:UpdateTooltip()
    end

    function OptionMixin:Option_OnLeave()
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end

    function OptionMixin:UpdateTooltip()
        local questInfo = self.questInfo
        if not questInfo or not self:IsShown() or not GameTooltip:IsOwned(self) then return end
        if not self:IsEnabled() or not Config.DBGlobal:GetVariable("ShowQuestPreviewTooltip") then
            self:Option_OnLeave()
            return
        end

        local previewInfo, isDataReady = ControlCenter_DataProvider.BuildQuestPreviewInfo(questInfo)
        SharedUtil.UpdateQuestTooltip(previewInfo, isDataReady, self.optionType == ControlCenter_Preload.Enum.OptionType.QuestIncomplete)
    end

    function OptionMixin:SetText(text)
        self.Label:SetText(text)
    end

    function OptionMixin:SetSublabelText(text)
        self.Sublabel:SetText(text or "")
        self.Sublabel:SetShown(text ~= nil and text ~= "")
    end

    function OptionMixin:SetImage(texture)
        self.IconTexture:SetTexture(texture)
    end

    function OptionMixin:SetTrivial(isTrivial)
        self.IconTexture:SetAlpha(isTrivial and 0.75 or 1)
        self.Label:SetAlpha(isTrivial and 0.75 or 1)
    end

    function OptionMixin:UpdateAnimation()
        local enabled = self:IsEnabled()
        local buttonState = self:GetButtonState()

        if not enabled then
            self.Background:Hide()
            self.ContainerFrame:ClearAllPoints()
            self.ContainerFrame:SetPoint("CENTER", self, "CENTER", 0, CONTENT_Y)
        elseif buttonState == "NORMAL" then
            self.Background:Hide()
            self.ContainerFrame:ClearAllPoints()
            self.ContainerFrame:SetPoint("CENTER", self, "CENTER", 0, CONTENT_Y)
        elseif buttonState == "HIGHLIGHTED" then
            self.Background:Show()
            self.ContainerFrame:ClearAllPoints()
            self.ContainerFrame:SetPoint("CENTER", self, "CENTER", 0, CONTENT_Y_HIGHLIGHTED)
        elseif buttonState == "PUSHED" then
            self.Background:Show()
            self.ContainerFrame:ClearAllPoints()
            self.ContainerFrame:SetPoint("CENTER", self, "CENTER", 0, CONTENT_Y_PUSHED)
        end

        self.ContainerFrame:SetAlpha(enabled and ALPHA_ENABLED or ALPHA_DISABLED)
    end

    function OptionMixin:PlayInteractSound()
        if ControlCenter.GetGossipSessionType() == ControlCenter_Preload.Enum.SessionType.GossipGreeting then
            Sound.PlaySound("UI", SOUNDKIT.IG_QUEST_LIST_SELECT)
        end
    end
end

do -- Group
    local GroupMixin = {}
    GossipOptionBase.GroupMixin = GroupMixin

    function GroupMixin:SetData(data)
        self.OptionListFrame:SetData(data)
    end

    function GossipOptionBase.OnOptionUpdate(element, index, value, alternate, darkBackground)
        local optionIndex = value.dialogOptionIndex
        local showOptionIndex = optionIndex and InputHandler.GetInputDevice() == InputHandler.Enum.InputDevices.KBM
        local name = alternate and value.alternateName or value.name
        local questInfo = value.questInfo
        local questLevel = questInfo and questInfo.questLevel
        local sublabelText
        if Config.DBGlobal:GetVariable("ShowQuestLevel") and questLevel and questLevel > 0 then
            local isDark = darkBackground or Config.DBGlobal:GetVariable("Theme") == env.Enum.Theme.Dark
            local colorCode = Dialog_Preload.GetQuestLevelColorCode(questInfo.questID, questLevel, isDark)
            sublabelText = format(L["DIALOG_QUEST_LEVEL"], questLevel)
            if colorCode then sublabelText = colorCode .. sublabelText .. "|r" end
        end

        element:SetSublabelText(sublabelText)
        element:SetText((showOptionIndex and optionIndex .. ". " or "") .. name)
        element:SetImage(value.contextIcon or value.icon)
        element:SetTrivial(questInfo and questInfo.questIsTrivial)
        element.optionType = value.optionType
        element.optionKey = value.optionKey
        element.questInfo = questInfo
        element:SetPushed(false)
        element:UpdateButtonState()
        if GameTooltip:IsShown() and GameTooltip:IsOwned(element) then
            element:Option_OnLeave()
            element:Option_OnEnter()
        end
    end
end
