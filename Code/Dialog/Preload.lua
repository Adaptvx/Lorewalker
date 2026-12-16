local env = select(2, ...)
local Path = env.modules:Import("packages\\path")
local UIKit = env.modules:Import("packages\\ui-kit")
local React = env.modules:Import("packages\\react")
local Dialog_Preload = env.modules:New("@\\Dialog\\Preload")

local GetContentDifficultyQuestForPlayer = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer

local EDIT_MODE_ATLAS = UIKit.Define.Texture_Atlas{ path = Path.Root .. "\\Art\\EditMode\\EditMode" }
Dialog_Preload.UIDEF = {
    Selection          = EDIT_MODE_ATLAS{ inset = 7, left = 0 / 16, right = 16 / 16, top = 0 / 16, bottom = 16 / 16 },
    IMChatBubbleShadow = UIKit.Define.Texture_Atlas{ path = Path.Root .. "\\Art\\Dialog\\ImmersiveMode\\ChatBubbleShadow", inset = 31, left = 0 / 64, right = 64 / 64, top = 0 / 64, bottom = 64 / 64 }
}

Dialog_Preload.TextColorSay = React.New(nil)
Dialog_Preload.TextColorEmote = React.New(nil)

local QUEST_LEVEL_COLOR_CODES = {
    trivial       = { light = "|cFF474747", dark = "|cFFBCBCBC" },
    standard      = { light = "|cFF1C531C", dark = "|cFF91DB87" },
    difficult     = { light = "|cFF5E4600", dark = "|cFFFFE080" },
    verydifficult = { light = "|cFF7F391A", dark = "|cFFFFAC64" },
    impossible    = { light = "|cFF911010", dark = "|cFFFFA0A4" }
}

function Dialog_Preload.GetQuestLevelColorCode(questID, questLevel, isDark)
    if not QuestDifficultyColors then return end

    local color = nil
    if GetContentDifficultyQuestForPlayer and GetDifficultyColor and questID and questID > 0 then
        color = GetDifficultyColor(GetContentDifficultyQuestForPlayer(questID))
    elseif GetQuestDifficultyColor then
        color = GetQuestDifficultyColor(questLevel)
    end
    if not color then return end

    for difficulty, colors in pairs(QUEST_LEVEL_COLOR_CODES) do
        if color == QuestDifficultyColors[difficulty] then
            return isDark and colors.dark or colors.light
        end
    end
end

function Dialog_Preload:UpdateTextColor()
    local say = ChatTypeInfo["MONSTER_SAY"]
    Dialog_Preload.TextColorSay:Set(UIKit.Define.Color_RGBA{ r = say.r * 255, g = say.g * 255, b = say.b * 255, a = 1 })

    local emote = ChatTypeInfo["MONSTER_EMOTE"]
    Dialog_Preload.TextColorEmote:Set(UIKit.Define.Color_RGBA{ r = emote.r * 255, g = emote.g * 255, b = emote.b * 255, a = 1 })
end

local EL = CreateFrame("Frame")
EL:RegisterEvent("UPDATE_CHAT_COLOR")
EL:SetScript("OnEvent", function(_, _, chatType)
    if chatType == "MONSTER_SAY" or chatType == "MONSTER_EMOTE" then
        Dialog_Preload:UpdateTextColor()
    end
end)

Dialog_Preload:UpdateTextColor()
