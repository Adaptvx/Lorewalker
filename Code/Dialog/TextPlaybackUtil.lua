local env = select(2, ...)
local L = env.L
local Config = env.Config
local LazyTimer = env.modules:Import("packages\\lazy-timer")
local TextPlaybackUtil = env.modules:New("@\\Dialog\\TextPlaybackUtil")

local strlenutf8 = strlenutf8
local gmatch = string.gmatch
local gsub = string.gsub
local byte = string.byte
local find = string.find
local format = string.format
local match = string.match
local sub = string.sub
local floor = math.floor
local max = math.max
local min = math.min
local tonumber = tonumber
local type = type
local concat = table.concat


local TEXT_PLAYBACK_INTERVAL = 0.05
local TEXT_PLAYBACK_PAUSE_DURATION = 0.125
local TEXT_PLAYBACK_ALPHA_GRADIENT_LENGTH = 20

local AlphaGradientFirstFrameTimer = LazyTimer.New()


local function GetPlaybackInterval(playbackSpeed)
    playbackSpeed = max(tonumber(playbackSpeed) or 1, 0.1)
    local playbackSpeedModifier = tonumber(L["PLAYBACK_SPEED_MODIFIER"]) or 1
    return TEXT_PLAYBACK_INTERVAL / (playbackSpeed * playbackSpeedModifier)
end


function TextPlaybackUtil.GetCharacterStartIndex(text, characterIndex)
    local byteIndex = 1
    local currentCharacterIndex = 0

    while byteIndex <= #text do
        local characterStartIndex = byteIndex
        local characterByte = byte(text, byteIndex)
        if characterByte <= 127 then
            byteIndex = byteIndex + 1
        elseif characterByte <= 223 then
            byteIndex = byteIndex + 2
        elseif characterByte <= 239 then
            byteIndex = byteIndex + 3
        elseif characterByte <= 247 then
            byteIndex = byteIndex + 4
        else
            byteIndex = byteIndex + 1
        end

        currentCharacterIndex = currentCharacterIndex + 1
        if currentCharacterIndex == characterIndex then return characterStartIndex end
    end
end

function TextPlaybackUtil.GetCharacterEndIndex(text, characterIndex)
    local startIndex = TextPlaybackUtil.GetCharacterStartIndex(text, characterIndex)
    if not startIndex then return end

    local characterByte = byte(text, startIndex)
    if characterByte <= 127 then return startIndex end
    if characterByte <= 223 then return startIndex + 1 end
    if characterByte <= 239 then return startIndex + 2 end
    if characterByte <= 247 then return startIndex + 3 end
end

function TextPlaybackUtil.GetSubstring(text, firstCharacter, lastCharacter)
    local startIndex = TextPlaybackUtil.GetCharacterStartIndex(text, firstCharacter)
    local endIndex = TextPlaybackUtil.GetCharacterEndIndex(text, lastCharacter)
    return startIndex and endIndex and sub(text, startIndex, endIndex) or ""
end

function TextPlaybackUtil.AdjustForEscapeSequences(text, characterCount)
    if characterCount >= strlenutf8(text) then return characterCount end

    local currentText = TextPlaybackUtil.GetSubstring(text, 1, characterCount)
    local textureStartIndex = find(currentText, "|T[^|]*$")
    if textureStartIndex then
        local textureEndIndex = find(text, "|t", textureStartIndex)
        if textureEndIndex then
            return strlenutf8(sub(text, 1, textureEndIndex + 1))
        end
    end

    local atlasStartIndex = find(currentText, "|A[^|]*$")
    if atlasStartIndex then
        local atlasEndIndex = find(text, "|a", atlasStartIndex)
        if atlasEndIndex then
            return strlenutf8(sub(text, 1, atlasEndIndex + 1))
        end
    end

    return characterCount
end

function TextPlaybackUtil.IsPauseCharacter(character)
    local pauseCharacters = L["PLAYBACK_PAUSE_CHARACTERS"]
    for index = 1, #pauseCharacters do
        if find(pauseCharacters[index], character, 1, true) then
            return true
        end
    end
    return false
end

function TextPlaybackUtil.IsPlaybackEnabled(key)
    return Config.DBGlobal:GetVariable("TextPlayback") and Config.DBGlobal:GetVariable(key)
end

function TextPlaybackUtil.IsAutoProgressEnabled()
    return Config.DBGlobal:GetVariable("TextPlayback_AutoProgress")
end

function TextPlaybackUtil.GetAutoProgressDelay()
    return max(tonumber(Config.DBGlobal:GetVariable("TextPlayback_AutoProgressDelay")) or 1, 0)
end

function TextPlaybackUtil.ShouldSplitParagraphs()
    return Config.DBGlobal:GetVariable("Immersive_SplitParagraphs")
end

local function ReplaceText(text, sourceIndices, pattern, replacement)
    if not sourceIndices then return (gsub(text, pattern, replacement)) end

    local indices, offset = {}, 1
    local function AppendIndices(lastIndex)
        for index = offset, lastIndex do
            indices[#indices + 1] = sourceIndices[index] or index
        end
    end

    local result = gsub(text, "()(" .. pattern .. ")()", function(startIndex, segment, endIndex)
        local value = type(replacement) == "function" and replacement(segment) or replacement
        AppendIndices(startIndex + #value - 1)
        offset = endIndex
        return value
    end)
    AppendIndices(#text)
    return result, indices
end

local function BreakAfterPunctuation(segment)
    return sub(segment, 1, 1) .. "\n"
end

local function FormatStoryLine(segment, sourceIndices, sourceOffset, emoteColorCode, isInEmote)
    local parts, indices = {}, {}
    local textIndex = 0
    local hasEmoteColor = false
    for index = 1, #segment do
        local character = sub(segment, index, index)
        if character == "<" or character == ">" then
            isInEmote = character == "<"
        else
            if isInEmote ~= hasEmoteColor then
                local colorCode = isInEmote and emoteColorCode or "|r"
                parts[#parts + 1] = colorCode
                textIndex = textIndex + #colorCode
                hasEmoteColor = isInEmote
            end
            parts[#parts + 1] = character
            textIndex = textIndex + 1
            indices[textIndex] = sourceIndices[sourceOffset + index]
        end
    end

    indices.lastTextIndex = textIndex
    if hasEmoteColor then parts[#parts + 1] = "|r" end
    return gsub(concat(parts), "%.%.%.", "…"), indices, isInEmote
end

function TextPlaybackUtil.SplitText(text, splitParagraphs, storyEmoteColorCode)
    if not text or type(text) ~= "string" then return end

    local sourceIndices = storyEmoteColorCode and {} or nil
    text, sourceIndices = ReplaceText(text, sourceIndices, " %s+", " ")
    text, sourceIndices = ReplaceText(text, sourceIndices, "|c%x%x%x%x%x%x%x%x", "")
    text, sourceIndices = ReplaceText(text, sourceIndices, "|r", "")
    if splitParagraphs then
        text, sourceIndices = ReplaceText(text, sourceIndices, "\n+", "\n")
    else
        text, sourceIndices = ReplaceText(text, sourceIndices, "[\\.|>|<|!|?|\n]%s+", BreakAfterPunctuation)
    end

    local lines = {}
    local lineSourceIndices = storyEmoteColorCode and {} or nil
    local isInEmote = false
    for offset, line in gmatch(text, "()([^\n]+)") do
        local firstIndex, segment = match(line, "^%s*()(.-)%s*$")
        if storyEmoteColorCode then
            local indices
            segment, indices, isInEmote = FormatStoryLine(segment, sourceIndices, offset + firstIndex - 2, storyEmoteColorCode, isInEmote)
            lineSourceIndices[#lines + 1] = segment ~= "" and indices or nil
        end
        if segment ~= "" then lines[#lines + 1] = segment end
    end

    return lines, lineSourceIndices
end

do --Plain text
    local TEXT_ESCAPE_PATTERNS = {
        A = "^|A.-|a()",
        H = "^|H.-|h()",
        T = "^|T.-|t()",
        c = "^|c%x%x%x%x%x%x%x%x()",
        h = "^|h()",
        r = "^|r()",
        W = "^|W()",
        w = "^|w()"
    }

    function TextPlaybackUtil.GetPlainTextWithSourceIndices(text)
        local parts, indices = {}, {}
        local function Append(part, startIndex)
            parts[#parts + 1] = part
            for index = startIndex, startIndex + #part - 1 do
                indices[#indices + 1] = index
            end
        end

        local offset = 1
        while offset <= #text do
            local escapeIndex = find(text, "|", offset, true) or #text + 1
            if escapeIndex > offset then Append(sub(text, offset, escapeIndex - 1), offset) end
            if escapeIndex > #text then break end

            local escape = sub(text, escapeIndex + 1, escapeIndex + 1)
            local pattern = TEXT_ESCAPE_PATTERNS[escape]
            local nextIndex = pattern and match(text, pattern, escapeIndex)
            if escape == "c" and not nextIndex then nextIndex = match(text, "^|cn[^|]-:()", escapeIndex) end

            if escape == "n" then
                Append("\n", escapeIndex)
                nextIndex = escapeIndex + 2
            elseif escape == "|" then
                Append("||", escapeIndex)
                nextIndex = escapeIndex + 2
            elseif not nextIndex then
                Append("|", escapeIndex)
                nextIndex = escapeIndex + 1
            end
            offset = nextIndex
        end

        return concat(parts), indices
    end
end

do --Sentence ranges
    local SENTENCE_ENDINGS = { ["."] = true, ["!"] = true, ["?"] = true, ["…"] = true }
    local CJK_SENTENCE_ENDINGS = { ["。"] = true, ["！"] = true, ["？"] = true }
    local SENTENCE_CLOSERS = {
        ['"'] = true,
        ["'"] = true,
        [")"] = true,
        ["]"] = true,
        [">"] = true,
        ["”"] = true,
        ["’"] = true,
        ["»"] = true,
        ["」"] = true,
        ["』"] = true,
        ["）"] = true
    }

    local function AddSentenceRange(ranges, text, startIndex, endIndex)
        if startIndex > endIndex then return end

        startIndex = find(text, "%S", startIndex)
        if not startIndex or startIndex > endIndex then return end

        local length = find(sub(text, startIndex, endIndex), "%S%s*$")
        ranges[#ranges + 1] = { startIndex = startIndex, endIndex = startIndex + length - 1 }
    end

    function TextPlaybackUtil.GetSentenceRanges(text)
        local ranges = {}
        local startIndex, endIndex = 1, nil
        local hasCJKEnding = false

        for index, character, nextIndex in gmatch(text, "()([%z\1-\127\194-\244][\128-\191]*)()") do
            if character == "\n" or character == "\r" then
                AddSentenceRange(ranges, text, startIndex, index - 1)
                startIndex, endIndex, hasCJKEnding = nextIndex, nil, false
            elseif SENTENCE_ENDINGS[character] or CJK_SENTENCE_ENDINGS[character] then
                endIndex = nextIndex - 1
                hasCJKEnding = hasCJKEnding or CJK_SENTENCE_ENDINGS[character]
            elseif endIndex then
                if SENTENCE_CLOSERS[character] then
                    endIndex = nextIndex - 1
                else
                    if hasCJKEnding or find(character, "%s") then
                        AddSentenceRange(ranges, text, startIndex, endIndex)
                        startIndex = index
                    end
                    endIndex, hasCJKEnding = nil, false
                end
            end
        end

        AddSentenceRange(ranges, text, startIndex, #text)
        return ranges
    end
end

function TextPlaybackUtil.CreateState(text, playbackSpeed)
    return {
        text           = text,
        elapsed        = 0,
        interval       = GetPlaybackInterval(playbackSpeed),
        pauseEnabled   = Config.DBGlobal:GetVariable("TextPlayback_PunctuationPausing"),
        pauseActive    = false,
        pauseElapsed   = 0,
        lastPauseIndex = nil
    }
end

function TextPlaybackUtil.Update(state, elapsed)
    if state.pauseActive then
        state.pauseElapsed = state.pauseElapsed + elapsed
        if state.pauseElapsed < TEXT_PLAYBACK_PAUSE_DURATION then return end

        state.pauseActive = false
        state.pauseElapsed = 0
    end

    state.elapsed = state.elapsed + elapsed

    local textLength = strlenutf8(state.text)
    local characterCount = min(floor(state.elapsed / state.interval) + 1, textLength)
    characterCount = TextPlaybackUtil.AdjustForEscapeSequences(state.text, characterCount)

    if state.pauseEnabled and state.lastPauseIndex ~= characterCount then
        local lastCharacter = TextPlaybackUtil.GetSubstring(state.text, characterCount, characterCount)
        if TextPlaybackUtil.IsPauseCharacter(lastCharacter) then
            state.lastPauseIndex = characterCount
            state.pauseActive = true
        end
    end

    local currentText = TextPlaybackUtil.GetSubstring(state.text, 1, characterCount)
    local remainingText = TextPlaybackUtil.GetSubstring(state.text, characterCount + 1, textLength)
    return currentText, remainingText, characterCount >= textLength, characterCount
end

function TextPlaybackUtil.CreateAlphaGradientState(text, playbackSpeed, firstFrameCallback)
    if firstFrameCallback then AlphaGradientFirstFrameTimer:Stop() end

    return {
        text               = text,
        elapsed            = 0,
        interval           = GetPlaybackInterval(playbackSpeed),
        firstFrameCallback = firstFrameCallback
    }
end

function TextPlaybackUtil.UpdateAlphaGradient(state, fontString, elapsed)
    state.elapsed = state.elapsed + elapsed
    local characterProgress = state.elapsed / state.interval
    local gradientLength = min(max(characterProgress, 1), TEXT_PLAYBACK_ALPHA_GRADIENT_LENGTH)
    local isFinished = not fontString:SetAlphaGradient(characterProgress, gradientLength)

    local firstFrameCallback = state.firstFrameCallback
    state.firstFrameCallback = nil
    if firstFrameCallback then
        AlphaGradientFirstFrameTimer:SetAction(firstFrameCallback)
        AlphaGradientFirstFrameTimer:Start(0)
    end

    return isFinished
end

function TextPlaybackUtil.StopAlphaGradientPlayback()
    AlphaGradientFirstFrameTimer:Stop()
end

function TextPlaybackUtil.GetPreviewHexColor(fontString)
    local previewAlpha = Config.DBGlobal:GetVariable("TextPlayback_ContentPreviewAlpha")
    if previewAlpha == 0 then return "000000" end

    local previewModifier = 0.2 + min(max(tonumber(previewAlpha) or 0.5, 0), 1) / 1.25
    local red, green, blue = fontString:GetTextColor()

    red = min(max(floor(red * previewModifier * 255), 0), 255)
    green = min(max(floor(green * previewModifier * 255), 0), 255)
    blue = min(max(floor(blue * previewModifier * 255), 0), 255)
    return format("%02x%02x%02x", red, green, blue)
end
