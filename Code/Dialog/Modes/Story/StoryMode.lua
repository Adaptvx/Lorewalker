local env = select(2, ...)
local Config = env.Config
local CallbackRegistry = env.modules:Import("packages\\callback-registry")
local UIAnim = env.modules:Import("packages\\ui-anim")
local UIKit_Utils = env.modules:Import("packages\\ui-kit\\utils")
local TextToSpeech = env.modules:Import("@\\TextToSpeech")
local ControlCenter = env.modules:Import("@\\Dialog\\ControlCenter")
local ControlCenter_Preload = env.modules:Import("@\\Dialog\\ControlCenter\\Preload")
local DialogFrame = env.modules:Import("@\\Dialog\\DialogFrame")
local Dialog_Preload = env.modules:Import("@\\Dialog\\Preload")
local Dialog_TextToSpeech = env.modules:Import("@\\Dialog\\TextToSpeech")
local SharedUtil = env.modules:Import("@\\Dialog\\SharedUtil")
local TextHighlight = env.modules:Import("@\\Dialog\\TextHighlight")
local TextPlaybackUtil = env.modules:Import("@\\Dialog\\TextPlaybackUtil")
local Modes_ModeHandler = env.modules:Import("@\\Dialog\\Modes\\ModeHandler")
local StoryMode_Preload = env.modules:Import("@\\Dialog\\Modes\\Story\\Preload")
local StoryMode = env.modules:New("@\\Dialog\\Modes\\StoryMode")

local CreateColor = CreateColor
local Mixin = Mixin


StoryMode.isActive = false
StoryMode.state = nil
StoryMode.npcGUID = nil


local function CloseSession()
    ControlCenter.CloseSession()
    CallbackRegistry.Trigger("DialogFrame.CloseSession")
end

local ACTION_HANDLERS = {
    [DialogFrame.Enum.Action.Goodbye]    = CloseSession,
    [DialogFrame.Enum.Action.Cancel]     = function()
        if ControlCenter.IsGossipQuest() then
            ControlCenter.DeclineCurrentQuest()
        else
            CloseSession()
        end
    end,
    [DialogFrame.Enum.Action.Accept]     = ControlCenter.AcceptCurrentQuest,
    [DialogFrame.Enum.Action.AutoAccept] = ControlCenter.AcceptCurrentQuest,
    [DialogFrame.Enum.Action.Continue]   = ControlCenter.ContinueCurrentQuest,
    [DialogFrame.Enum.Action.Complete]   = ControlCenter.CompleteCurrentQuest
}

local function ShowGossipOptions()
    StoryMode.state = StoryMode_Preload.Enum.PlaybackState.Options
    LWStoryDialogBox.AnimGroup:Stop()
    LWStoryDialogBox.AnimGroup:Play(LWStoryDialogBox, "OPTIONS")
    LWStoryDialogBox:SetArrowShown(false)
    LWDialogFrame:HideQuestModelFrame()
    LWDialogFrame:Close(true)
    LWOptionsBox:RefreshOptions()
    LWOptionsBox:Open()
end

local function ShowQuestState()
    StoryMode.state = StoryMode_Preload.Enum.PlaybackState.Quest
    LWOptionsBox:CloseImmediately()
    LWStoryDialogBox:SetArrowShown(false)
    LWStoryDialogBox:Close()
    LWDialogFrame:RefreshQuestFrame()
    LWDialogFrame:RefreshQuestModelFrame()
    LWDialogFrame:Open()
    LWDialogFrame.QuestFrame.ScrollContainer:SetVerticalScroll(0, true)
    LWDialogFrame.QuestFrame:_Render()
    LWDialogFrame:RefreshEdgeFade()
end

local function OnDialogueFinished()
    if not StoryMode.isActive then return end

    if ControlCenter.GetQuestSessionType() then
        ShowQuestState()
    elseif ControlCenter.GetGossipSessionType() then
        ShowGossipOptions()
    end
end

local function ShowDialogue(text, dividerText)
    if not LWStoryDialogBox.isLoaded then return end
    LWOptionsBox:CloseImmediately()

    local npcGUID = ControlCenter.GetNPCGUID()
    if StoryMode.npcGUID ~= npcGUID then
        LWStoryDialogBox:CloseImmediately()
        StoryMode.npcGUID = npcGUID
    end

    StoryMode.state = StoryMode_Preload.Enum.PlaybackState.Dialogue
    LWStoryModeControls:Show()
    LWStoryDialogBox:SetArrowShown(true)
    LWDialogFrame:HideQuestModelFrame()
    LWDialogFrame:Close(true)
    LWStoryDialogBox:SetTitle(ControlCenter.GetNPCName())
    LWStoryDialogBox:SetDividerText(dividerText)

    if LWStoryDialogBox:SetMessage(text) then
        LWStoryDialogBox:Open()
    else
        OnDialogueFinished()
    end
end

local function Refresh()
    if ControlCenter.GetGossipSessionType() then
        StoryMode.OnShowGossip()
    elseif ControlCenter.GetQuestSessionType() then
        StoryMode.OnShowQuest()
    else
        StoryMode.state = nil
        LWStoryModeControls:Hide()
        LWStoryDialogBox:Close()
        LWOptionsBox:Close()
        LWDialogFrame:HideQuestModelFrame()
        LWDialogFrame:Close()
    end
end

function StoryMode.Activate()
    StoryMode.isActive = true
    LWDialogFrame:SetDefaultTextShown(false)
    Refresh()
end

function StoryMode.Deactivate()
    StoryMode.isActive = false
    StoryMode.state = nil
    StoryMode.npcGUID = nil
    LWStoryModeControls:Hide()
    LWStoryDialogBox:Close()
    LWOptionsBox:CloseImmediately()
    LWDialogFrame:HideQuestModelFrame()
    LWDialogFrame:Close()
end

function StoryMode.OnQuestRewardChoiceSelected()
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Quest then return end
    LWDialogFrame:UpdateFooterButtons()
end

function StoryMode.OnSessionEnd()
    if not StoryMode.isActive then return end
    StoryMode.state = nil
    StoryMode.npcGUID = nil
    LWStoryModeControls:Hide()
    LWStoryDialogBox:CloseImmediately()
    LWOptionsBox:CloseImmediately()
    LWDialogFrame:HideQuestModelFrame()
    LWDialogFrame:Close()
end

function StoryMode.OnShowGossip()
    if not StoryMode.isActive then return end
    ShowDialogue(ControlCenter.GetGossipText())
end

function StoryMode.OnHideGossip(_, interactionIsContinuing)
    if not StoryMode.isActive then return end
    LWOptionsBox:CloseImmediately()
    LWDialogFrame:Close(interactionIsContinuing)

    if not interactionIsContinuing then
        StoryMode.state = nil
        LWStoryModeControls:Hide()
        LWStoryDialogBox:Close()
    end
end

function StoryMode.OnUpdateGossip()
    if not StoryMode.isActive then return end

    if StoryMode.state == StoryMode_Preload.Enum.PlaybackState.Dialogue then
        if LWStoryDialogBox.isFinished then
            OnDialogueFinished()
        end
        return
    end

    if StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Options then return end
    if not ControlCenter.IsGossipValidForUpdate() then return end
    LWOptionsBox:RefreshOptions()
    LWOptionsBox:Open()
end

function StoryMode.OnShowQuest()
    if not StoryMode.isActive then return end
    ShowDialogue(ControlCenter.GetQuestText(), ControlCenter.GetQuestName())
end

function StoryMode.OnHideQuest()
    if not StoryMode.isActive then return end
    StoryMode.state = nil
    LWStoryModeControls:Hide()
    LWStoryDialogBox:Close()
    LWOptionsBox:CloseImmediately()
    LWDialogFrame:HideQuestModelFrame()
    LWDialogFrame:Close()
end

function StoryMode.OnUpdateQuest()
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Quest then return end
    if not ControlCenter.GetQuestSessionType() then return end
    LWDialogFrame:RefreshQuestFrame()
    LWDialogFrame:RefreshQuestModelFrame()
    LWDialogFrame.QuestFrame:_Render()
end

function StoryMode.OnPortraitUpdate()
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Quest then return end
    if not ControlCenter.GetQuestSessionType() then return end
    LWDialogFrame:RefreshQuestModelFrame()
end

function StoryMode.OnCloseSessionRequested()
    if not StoryMode.isActive then return end
    CloseSession()
end

function StoryMode.OnActionRequested(_, action)
    if not StoryMode.isActive then return end

    local handler = ACTION_HANDLERS[action]
    if handler then handler() end
end

function StoryMode.OnGossipOptionSelectionRequested(_, optionType, optionKey)
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Options then return end
    if optionType == ControlCenter_Preload.Enum.OptionType.Goodbye then
        DialogFrame.RequestAction(DialogFrame.Enum.Action.Goodbye)
    else
        ControlCenter.SelectGossipOption(optionType, optionKey)
    end
end

function StoryMode.OnQuestRewardSelectionRequested(_, rewardIndex)
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Quest then return end
    ControlCenter.SelectQuestReward(rewardIndex)
end


local StoryDialogBoxMixin = {}
local TTS_HIGHLIGHT_OPTIONS = { dimmedOpacity = 0.2, highlightedOpacity = 0.8 }

function StoryDialogBoxMixin:OnLoad()
    self.isLoaded = true
    self.messages = nil
    self.messageSourceIndices = nil
    self.messageIndex = nil
    self.sourceText = nil
    self.isFinished = false
    self.textPlaybackState = nil
    self.autoProgressTimer = nil
    self.isTTSPlaying = false

    self:SetScript("OnMouseUp", self.OnMouseUp)
    self:SetScript("OnUpdate", self.OnUpdate)
    CallbackRegistry.Add("Dialog.TextToSpeechPlaybackChanged", function() self:UpdateTTSHighlight() end)
    SharedUtil.InitializeBoundsForFrame(self, "storyDialogBoxBounds", self, 1)

    self:RestorePosition()
    self:SetArrowShown(true)
    self:Hide()
end

function StoryDialogBoxMixin:OnMouseUp(button)
    if button ~= "LeftButton" or self.isDragging then return end
    self:NextDialog()
end

function StoryDialogBoxMixin:OnUpdate(elapsed)
    if self.AnimGroup:IsPlaying(self, "HIDE") then return end
    self:OnTextPlaybackUpdate(elapsed)
end

function StoryDialogBoxMixin:PreviousDialog()
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Dialogue then return false end
    if not self:IsShown() or not self.messageIndex or self.messageIndex <= 1 then return false end

    if Dialog_TextToSpeech.GetPlaybackState(self.sourceText) then Dialog_TextToSpeech.Stop() end
    if not self:SetMessageToIndex(self.messageIndex - 1) then return false end
    self:StopTextPlayback(true)
    return true
end

function StoryDialogBoxMixin:NextDialog()
    if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Dialogue then return false end

    if self.textPlaybackState then
        self:CancelAutoProgress()
        self:StopTextPlayback(true)
        return true
    end

    return self:ShowNextMessage()
end

function StoryDialogBoxMixin:RestorePosition()
    SharedUtil.RestoreBounds(self)
end

function StoryDialogBoxMixin:GetDefaultPosition()
    return "BOTTOM", UIParent, "BOTTOM", 0, 20
end

function StoryDialogBoxMixin:SetDefaultPosition()
    local point, relativeTo, relativePoint, x, y = self:GetDefaultPosition()
    self:ClearAllPoints()
    self:SetPoint(point, relativeTo, relativePoint, x, y)
end

function StoryDialogBoxMixin:SetTitle(title)
    self.TitleText:SetText(title or "")
end

function StoryDialogBoxMixin:SetDividerText(text)
    self.Divider:SetText(text)
end

function StoryDialogBoxMixin:ClearTTSHighlight()
    if self.ttsHighlight then self.ttsHighlight:Clear() end
end

function StoryDialogBoxMixin:SetText(text)
    self:ClearTTSHighlight()
    self.ContentText:SetText(text or "")
    self.ContentText:ClearAlphaGradient()
    self:_Render()
end

function StoryDialogBoxMixin:SetArrowShown(shown)
    local arrow = self.Arrow
    self.ArrowAnimGroup:Stop()

    if shown then
        arrow:ClearAllPoints()
        arrow:SetPoint("CENTER", self.ArrowFrame, "CENTER", 0, 0)
        arrow:Show()
        self.ArrowAnimGroup:Play(arrow, "SHOW"):onFinish(function()
            if arrow:IsVisible() then self.ArrowAnimGroup:Play(arrow, "BOB") end
        end)
    elseif arrow:IsShown() then
        self.ArrowAnimGroup:Play(arrow, "HIDE"):onFinish(function() arrow:Hide() end)
    end
end

function StoryDialogBoxMixin:HasMessage()
    return self.messages and self.messages[1] ~= nil
end

function StoryDialogBoxMixin:CancelAutoProgress()
    if not self.autoProgressTimer then return end

    self.autoProgressTimer:Cancel()
    self.autoProgressTimer = nil
end

function StoryDialogBoxMixin:StopTextPlayback(showFullText)
    local playbackState = self.textPlaybackState
    self.textPlaybackState = nil
    self.ContentText:ignoreParentAlpha(false)
    self.ContentText:ClearAlphaGradient()

    if showFullText and playbackState then
        self:SetText(playbackState.text)
        self.ContentText:SetAlpha(1)
    end
end

function StoryDialogBoxMixin:IsPlaybackEnabled()
    local isTTSAutoplayEnabled = Config.DBGlobal:GetVariable("TextToSpeech") and Config.DBGlobal:GetVariable("TextToSpeech_Autoplay")
    return not self.isTTSPlaying and not isTTSAutoplayEnabled and TextPlaybackUtil.IsPlaybackEnabled("TextPlayback_Story")
end

function StoryDialogBoxMixin:IsAutoProgressEnabled()
    return TextPlaybackUtil.IsPlaybackEnabled("TextPlayback_Story") and TextPlaybackUtil.IsAutoProgressEnabled()
end

function StoryDialogBoxMixin:ScheduleAutoProgress()
    self:CancelAutoProgress()
    if not self:IsAutoProgressEnabled() then return end

    local delay = TextPlaybackUtil.GetAutoProgressDelay()
    local sourceText = self.sourceText
    local messageIndex = self.messageIndex

    self.autoProgressTimer = C_Timer.NewTimer(delay, function()
        self.autoProgressTimer = nil
        if not self:IsAutoProgressEnabled() then return end
        if not StoryMode.isActive or StoryMode.state ~= StoryMode_Preload.Enum.PlaybackState.Dialogue then return end
        if not self:IsShown() or self.isFinished then return end
        if self.sourceText ~= sourceText or self.messageIndex ~= messageIndex then return end

        self:ShowNextMessage()
    end)
end

function StoryDialogBoxMixin:OnTextPlaybackFinished()
    local playbackState = self.textPlaybackState
    if not playbackState then return end

    self:StopTextPlayback(true)
    self:ScheduleAutoProgress()
end

function StoryDialogBoxMixin:OnTextPlaybackUpdate(elapsed)
    local playbackState = self.textPlaybackState
    if not playbackState then return end

    if not self:IsPlaybackEnabled() then
        self:CancelAutoProgress()
        self:StopTextPlayback(true)
        return
    end

    if playbackState.elapsed == 0 then self.ContentText:SetAlpha(1) end

    local isFinished = TextPlaybackUtil.UpdateAlphaGradient(playbackState, self.ContentText, elapsed)
    if isFinished and not self.AnimGroup:IsPlaying(self, "SHOW") then
        self:OnTextPlaybackFinished()
    end
end

function StoryDialogBoxMixin:StartTextPlayback(text)
    self:CancelAutoProgress()
    self:StopTextPlayback()
    self:SetText(text)

    if not self:IsPlaybackEnabled() then
        self.ContentText:SetAlpha(1)
        return
    end

    local playbackSpeed = Config.DBGlobal:GetVariable("Story_PlaybackSpeed")
    self.textPlaybackState = TextPlaybackUtil.CreateAlphaGradientState(text, playbackSpeed)
    self.ContentText:ignoreParentAlpha(true)
    self.ContentText:SetAlpha(0)
end

function StoryDialogBoxMixin:SetMessageToIndex(index)
    local message = self.messages and self.messages[index]
    if not message then return false end

    self.messageIndex = index
    self:StartTextPlayback(message)
    return true
end

function StoryDialogBoxMixin:SetMessage(text)
    local splitParagraphs = TextPlaybackUtil.ShouldSplitParagraphs()
    local emoteColor = UIKit_Utils:ProcessColor(Dialog_Preload.TextColorEmote:Get())
    local emoteColorCode = CreateColor(emoteColor.r, emoteColor.g, emoteColor.b):GenerateHexColorMarkup()
    self.messages, self.messageSourceIndices = TextPlaybackUtil.SplitText(text, splitParagraphs, emoteColorCode)
    self.messageIndex = nil
    self.sourceText = text
    self.isFinished = false
    self.isTTSPlaying = false

    if self:SetMessageToIndex(1) then return true end

    self:CancelAutoProgress()
    self:StopTextPlayback()
    self:ClearTTSHighlight()
    return false
end

local function GetMessageHighlightRange(indices, sentenceRange)
    if not sentenceRange then return end

    local startIndex, endIndex
    for index = 1, indices.lastTextIndex do
        local sourceIndex = indices[index]
        if sourceIndex then
            if sourceIndex > sentenceRange.endIndex then break end
            if sourceIndex >= sentenceRange.startIndex then
                startIndex = startIndex or index
                endIndex = index
            end
        end
    end

    if startIndex then return { startIndex = startIndex, endIndex = endIndex } end
end

function StoryDialogBoxMixin:UpdateTTSHighlight()
    if not StoryMode.isActive or not self:IsShown() or not self.messageIndex or self.AnimGroup:IsPlaying(self, "HIDE") then return end

    local wasPlaying = self.isTTSPlaying
    local isPlaying, sentenceRange = Dialog_TextToSpeech.GetPlaybackState(self.sourceText)
    self.isTTSPlaying = isPlaying

    if not isPlaying then
        if self.ttsHighlight then self.ttsHighlight:SetRange(nil) end
        if wasPlaying and not self.isFinished then self:ScheduleAutoProgress() end
        return
    end

    self:CancelAutoProgress()
    if self.textPlaybackState then self:StopTextPlayback(true) end

    local messageIndices = self.messageSourceIndices
    if sentenceRange and not self.isFinished and self:IsAutoProgressEnabled() then
        local index = self.messageIndex
        while messageIndices[index + 1] do
            local indices = messageIndices[index]
            if (indices[indices.lastTextIndex] or 0) >= sentenceRange.startIndex then break end
            index = index + 1
        end
        if index ~= self.messageIndex then self:SetMessageToIndex(index) end
    end

    if not self.ttsHighlight then
        self.ttsHighlight = TextHighlight.New(self.ContentText, TTS_HIGHLIGHT_OPTIONS)
    end
    local range = GetMessageHighlightRange(messageIndices[self.messageIndex], sentenceRange)
    if not sentenceRange then range = false end
    self.ttsHighlight:SetRange(range)
end

function StoryDialogBoxMixin:ShowNextMessage()
    if not self:IsShown() or not self:HasMessage() then return false end

    if self.messageIndex >= #self.messages then
        self.isFinished = true
        self:CancelAutoProgress()
        self:StopTextPlayback(true)
        if TextPlaybackUtil.IsPlaybackEnabled("TextPlayback_Story") and Config.DBGlobal:GetVariable("TextPlayback_AutoClose") and ControlCenter.GetGossipSessionType() and not ControlCenter.HasGossipOptions() then
            CloseSession()
            return true
        end
        OnDialogueFinished()
        return true
    end

    self.ArrowAnimGroup:Stop()
    self.ArrowAnimGroup:Play(self.Arrow, "INTERACT"):onFinish(function()
        if self.Arrow:IsVisible() then self.ArrowAnimGroup:Play(self.Arrow, "BOB") end
    end)
    if not self:SetMessageToIndex(self.messageIndex + 1) then return false end
    self:UpdateTTSHighlight()
    return true
end

function StoryDialogBoxMixin:Open()
    self:Show()
    self.AnimGroup:Stop()
    self.AnimGroup:Play(self, "SHOW")
end

function StoryDialogBoxMixin:Close()
    self:CancelAutoProgress()
    self:StopTextPlayback(true)
    self:ClearTTSHighlight()
    self.isTTSPlaying = false
    if not self:IsShown() or self.AnimGroup:IsPlaying(self, "HIDE") then return end
    self.AnimGroup:Stop()
    self.AnimGroup:Play(self, "HIDE"):onFinish(function() self:Hide() end)
end

function StoryDialogBoxMixin:CloseImmediately()
    self:CancelAutoProgress()
    self:StopTextPlayback(true)
    self:ClearTTSHighlight()
    self.isTTSPlaying = false
    self.AnimGroup:Stop()
    self:Hide()
end

StoryDialogBoxMixin.AnimGroup = UIAnim.New()
do
    local FadeIn = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(0.25):from(0):to(1)
    StoryDialogBoxMixin.AnimGroup:State("SHOW", function(frame)
        FadeIn:Play(frame)
    end)

    local FadeToOptions = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(0.25):to(0.5)
    StoryDialogBoxMixin.AnimGroup:State("OPTIONS", function(frame)
        FadeToOptions:Play(frame)
    end)

    local FadeOut = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(0.125):to(0)
    StoryDialogBoxMixin.AnimGroup:State("HIDE", function(frame)
        FadeOut:Play(frame)
    end)
end

StoryDialogBoxMixin.ArrowAnimGroup = UIAnim.New()
do
    local FadeIn = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(0.25):from(0):to(1)
    StoryDialogBoxMixin.ArrowAnimGroup:State("SHOW", function(frame)
        FadeIn:Play(frame)
    end)

    local FadeOut = UIAnim.Animate():property(UIAnim.Enum.Property.Alpha):duration(0.125):to(0)
    StoryDialogBoxMixin.ArrowAnimGroup:State("HIDE", function(frame)
        FadeOut:Play(frame)
    end)

    local Bob = UIAnim.Animate():property(UIAnim.Enum.Property.PosY):easing(UIAnim.Enum.Easing.SineInOut):duration(0.6):from(0):to(-4):loop(UIAnim.Enum.Looping.Yoyo)
    StoryDialogBoxMixin.ArrowAnimGroup:State("BOB", function(frame)
        Bob:Play(frame)
    end)

    local InteractMoveOut = UIAnim.Animate():property(UIAnim.Enum.Property.PosY):easing(UIAnim.Enum.Easing.SineIn):duration(0.25)
    local InteractMoveIn = UIAnim.Animate():wait(0.25):property(UIAnim.Enum.Property.PosY):easing(UIAnim.Enum.Easing.SineOut):duration(0.25):from(5):to(0)
    local InteractFadeIn = UIAnim.Animate():wait(0.25):property(UIAnim.Enum.Property.Alpha):duration(0.125):to(1)
    StoryDialogBoxMixin.ArrowAnimGroup:State("INTERACT", function(frame)
        local _, _, _, _, offsetY = frame:GetPoint()
        InteractMoveOut:to(offsetY - 5):Play(frame)
        FadeOut:Play(frame)
        InteractMoveIn:Play(frame)
        InteractFadeIn:Play(frame)
    end)
end


Mixin(LWStoryDialogBox, StoryDialogBoxMixin)


do
    local frame = LWStoryModeControls

    local function UpdateTTSButton()
        if not frame:IsShown() then return end
        frame.TTSButton:SetShown(Dialog_TextToSpeech.IsEligible())
        frame.TTSButton:SetEnabled(TextToSpeech.IsAvailable())
        frame:_Render()
    end

    frame.SettingButton:HookClick(DialogFrame.OpenSettingsMenu)
    frame.TTSButton:HookClick(function(_, button)
        if button == "LeftButton" then Dialog_TextToSpeech.Toggle() end
    end)
    frame:HookScript("OnShow", UpdateTTSButton)
    CallbackRegistry.Add("Dialog.TextToSpeechChanged", UpdateTTSButton)
end


CallbackRegistry.Add("Preload.AddonReady", function()
    LWStoryDialogBox:OnLoad()
    if StoryMode.isActive then Refresh() end
end)



CallbackRegistry.Add("ControlCenter.QuestRewardChoiceSelected", StoryMode.OnQuestRewardChoiceSelected)
CallbackRegistry.Add("ControlCenter.SessionEnd", StoryMode.OnSessionEnd)
CallbackRegistry.Add("ControlCenter.ShowGossip", StoryMode.OnShowGossip)
CallbackRegistry.Add("ControlCenter.HideGossip", StoryMode.OnHideGossip)
CallbackRegistry.Add("ControlCenter.UpdateGossip", StoryMode.OnUpdateGossip)
CallbackRegistry.Add("ControlCenter.ShowQuest", StoryMode.OnShowQuest)
CallbackRegistry.Add("ControlCenter.HideQuest", StoryMode.OnHideQuest)
CallbackRegistry.Add("ControlCenter.UpdateQuest", StoryMode.OnUpdateQuest)
CallbackRegistry.Add("UNIT_PORTRAIT_UPDATE", StoryMode.OnPortraitUpdate)
CallbackRegistry.Add("PORTRAITS_UPDATED", StoryMode.OnPortraitUpdate)
CallbackRegistry.Add(DialogFrame.Events.CloseSessionRequested, StoryMode.OnCloseSessionRequested)
CallbackRegistry.Add(DialogFrame.Events.ActionRequested, StoryMode.OnActionRequested)
CallbackRegistry.Add(DialogFrame.Events.GossipOptionSelectionRequested, StoryMode.OnGossipOptionSelectionRequested)
CallbackRegistry.Add(DialogFrame.Events.QuestRewardSelectionRequested, StoryMode.OnQuestRewardSelectionRequested)


Modes_ModeHandler.RegisterMode(env.Enum.Mode.Story, StoryMode)
