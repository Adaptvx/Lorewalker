local env = select(2, ...)
local LazyTimer = env.modules:Import("packages\\lazy-timer")
local Pool = env.modules:Import("packages\\pool")
local UIAnim = env.modules:Import("packages\\ui-anim")
local TextHighlight = env.modules:New("@\\Dialog\\TextHighlight")

local CreateFrame = CreateFrame
local CreateFromMixins = CreateFromMixins
local ipairs = ipairs
local pairs = pairs
local max = math.max
local min = math.min


local FADE_DURATION = 0.15


local function CreateClip()
    local clip = CreateFrame("Frame")
    clip:SetClipsChildren(true)
    clip.Content = CreateFrame("Frame", nil, clip)
    clip.Text = clip.Content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    clip.Text:SetAllPoints(clip.Content)
    return clip
end

local function ResetClip(_, clip)
    clip:Hide()
    clip:ClearAllPoints()
    clip.Content:ClearAllPoints()
    clip.Text:SetText(nil)
end

local TextHighlightPool = Pool.New(CreateClip, ResetClip)

local function ReleaseClips(highlight, keptRange)
    for clip, range in pairs(highlight.clips) do
        if range ~= keptRange then
            TextHighlightPool:Release(clip)
            highlight.clips[clip] = nil
        end
    end
end

local function ShowClips(highlight, range, alpha)
    local label = highlight.label
    local areas = label:CalculateScreenAreaFromCharacterSpan(range.startIndex, range.endIndex + 1)
    if not areas then return end

    local text = label:GetText()
    local r, g, b = label:GetTextColor()
    for _, area in ipairs(areas) do
        if area.width > 0 and area.height > 0 then
            local clip = TextHighlightPool:Acquire()
            highlight.clips[clip] = range
            clip:SetParent(label)
            clip:SetFrameLevel(label:GetFrameLevel() + 1)
            clip:SetPoint("BOTTOMLEFT", label, "BOTTOMLEFT", area.left, area.bottom)
            clip:SetSize(area.width, area.height)
            clip.Content:SetFrameLevel(clip:GetFrameLevel() + 1)
            clip.Content:SetAllPoints(label)

            local clipText = clip.Text
            clipText:SetFontObject(label:GetFontObject())
            clipText:SetTextColor(r, g, b, 1)
            clipText:SetJustifyH(label:GetJustifyH())
            clipText:SetJustifyV(label:GetJustifyV())
            clipText:SetSpacing(label:GetSpacing())
            clipText:SetWordWrap(label:CanWordWrap())
            clipText:SetNonSpaceWrap(label:CanNonSpaceWrap())
            clipText:SetIndentedWordWrap(label:GetIndentedWordWrap())
            clipText:SetText(text)

            clip:SetAlpha(alpha)
            clip:Show()
        end
    end
end

local function FadeHighlight(highlight)
    local label = highlight.label
    local range = highlight.highlightedRange
    local isActive = range ~= nil
    local initialTextOpacity = label:GetTextAlpha()
    local targetTextOpacity = highlight.dimmedOpacity
    if not isActive then
        targetTextOpacity = highlight.originalTextAlpha * highlight.originalLabelAlpha
    end

    local initialClipOpacities = {}
    for clip in pairs(highlight.clips) do
        initialClipOpacities[clip] = initialTextOpacity + clip:GetAlpha() * (1 - initialTextOpacity)
    end

    highlight.animation = UIAnim.AnimateNumber(0, 1, FADE_DURATION, UIAnim.Enum.Easing.SineInOut, function(progress)
        local textOpacity = initialTextOpacity + (targetTextOpacity - initialTextOpacity) * progress
        local remainingOpacity = 1 - textOpacity
        label:SetTextAlpha(textOpacity)

        for clip, initialOpacity in pairs(initialClipOpacities) do
            local targetOpacity = highlight.clips[clip] == range and highlight.highlightedOpacity or targetTextOpacity
            local combinedOpacity = initialOpacity + (targetOpacity - initialOpacity) * progress
            local clipAlpha = 0
            if remainingOpacity > 0 then
                clipAlpha = (combinedOpacity - textOpacity) / remainingOpacity
            end
            clip:SetAlpha(min(max(clipAlpha, 0), 1))
        end
    end, function()
        highlight.animation = nil
        if isActive then
            ReleaseClips(highlight, range)
        else
            highlight:Clear()
        end
    end)
end


local TextHighlightMixin = {}

function TextHighlightMixin:SetRange(range, refreshLayout)
    if not refreshLayout and self.highlightedRange == range then return end

    if not self.originalTextAlpha then
        if range == nil then return end

        local label = self.label
        self.originalTextAlpha = label:GetTextAlpha()
        self.originalLabelAlpha = label:GetAlpha()
        label:SetTextAlpha(self.originalTextAlpha * self.originalLabelAlpha)
        label:SetAlpha(1)
    end

    if self.animation then self.animation:Stop() end

    local initialClipAlpha = 0
    if refreshLayout then
        for clip, clipRange in pairs(self.clips) do
            if clipRange == range then
                initialClipAlpha = clip:GetAlpha()
                break
            end
        end
        ReleaseClips(self)
    end
    if range then ShowClips(self, range, initialClipAlpha) end
    self.highlightedRange = range
    FadeHighlight(self)
end

function TextHighlightMixin:Clear()
    self.refreshTimer:Stop()
    if not self.originalTextAlpha then return end

    if self.animation then self.animation:Stop() end
    ReleaseClips(self)
    self.label:SetTextAlpha(self.originalTextAlpha)
    self.label:SetAlpha(self.originalLabelAlpha)
    self.animation = nil
    self.originalTextAlpha = nil
    self.originalLabelAlpha = nil
    self.highlightedRange = nil
end


function TextHighlight.New(label, options)
    local highlight = CreateFromMixins(TextHighlightMixin)
    highlight.label = label
    highlight.clips = {}
    highlight.dimmedOpacity = options.dimmedOpacity
    highlight.highlightedOpacity = options.highlightedOpacity
    highlight.refreshTimer = LazyTimer.New()

    local function Refresh() highlight:SetRange(highlight.highlightedRange, true) end
    highlight.refreshTimer:SetAction(Refresh)
    label:HookScript("OnHide", function() highlight:Clear() end)
    label:HookScript("OnShow", Refresh)
    label:HookScript("OnSizeChanged", function()
        if not highlight.originalTextAlpha then return end
        highlight.refreshTimer:Start(0)
    end)

    return highlight
end
