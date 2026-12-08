local addonName, AGS = ...

_G["ForeverGearScanner"] = AGS
local L = AGS.L or {}

AGS.Results = {}
AGS.RawResults = {}
AGS.Filters = {
    name = "",
    minLevel = 0, maxLevel = 0,
    classID = nil,      -- nil = Both Weapon & Armor, or Enum.ItemClass.Weapon / Armor
    subClassID = nil,   -- subclass ID from C_AuctionHouse.GetAuctionItemSubClasses
    invTypeFilter = "", -- INVTYPE string, e.g. "INVTYPE_HEAD"
    qualityIndex = 0,   -- 0 = Any, 1 = Poor(0), 2 = Common(1), etc.
    usableOnly = false,
    upgradesOnly = false,
    pawnScale = nil,    -- nil = Any visible Pawn spec (highest %), or ScaleName

    maxBuyout = 0,
    minDamage = 0, maxDamage = 0,
    minDPS = 0, maxDPS = 0,
    minSpeed = 0, maxSpeed = 0,
    minArmor = 0, maxArmor = 0,
    stats = {}
}

AGS.IsScanning = false
AGS.IsFullScanning = false
AGS.SortKey = "buyout"
AGS.SortDescending = false

-- Fallback hidden tooltip if C_TooltipInfo isn't available for an itemKey
local scanTip = CreateFrame("GameTooltip", "FGS_ScanTip", UIParent, "GameTooltipTemplate")
scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
f:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
f:RegisterEvent("ITEM_KEY_ITEM_INFO_RECEIVED")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
f:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
f:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
f:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
f:RegisterEvent("AUCTION_HOUSE_BROWSE_FAILURE")
f:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
f:RegisterEvent("AUCTION_HOUSE_SHOW_ERROR")
f:RegisterEvent("UI_ERROR_MESSAGE")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
f:RegisterEvent("PLAYER_LEVEL_UP")
f:RegisterEvent("SKILL_LINES_CHANGED")

local SCAN_STATE_IDLE              = 0
local SCAN_STATE_BROWSING          = 1
local SCAN_STATE_PROCESSING        = 2
local SCAN_STATE_THROTTLED         = 3
local SCAN_STATE_REPLICATE_WAIT    = 4
local SCAN_STATE_REPLICATE_PROCESS = 5

local CACHE_TTL_SECONDS           = 1800 -- 30 min snapshot retention across /reload
local CACHE_MAX_ITEMS             = 6000
local CACHE_VERSION               = 2
local MAX_CACHED_VARIANTS_PER_ITEM = 15

local ITEM_DB_VERSION             = 1
local ITEM_DB_MAX_ENTRIES         = 20000

local scanState = {
    phase = SCAN_STATE_IDLE,
    pendingResults = {},
    retryQueue = {},
    retryWaitUntil = 0,
    batchIndex = 0,
    batchPerFrame = 20, -- C_TooltipInfo is data-only and fast
    lastRequestTime = 0,
    pendingBuyItem = nil,
    buySentTime = 0,
    pendingInspectItem = nil,
    inspectSentTime = 0,
    activePurchase = nil,
    pendingResolveItem = nil,
    resolveCandidates = {},
    resolveQueue = {},
    resolveWaitUntil = 0,
    resolveSentTime = 0,
    resolveCount = 0,
    resolveMaxPerScan = 250,
    refreshQueue = {},
    pendingRefresh = nil,
    refreshTotal = 0,
    refreshDone = 0,
    forceRefreshPrices = false,
    pendingHyperlinkItems = {},
    pendingQuery = nil,
    pendingMore = false,
    hasReceivedFirstPage = false,
    moreInFlight = false,
    replicateTotal = 0,
    replicateIndex = 0,
    replicateRetryQueue = {},
    replicateRetryNext = {},
    replicateRetryIndex = 1,
    replicateRetryPass = 0,
    replicateRetryWaitUntil = 0,
    replicateGearCount = 0,
    replicateStageItems = nil,
    auctionatorIngestQueue = nil,
    auctionatorIngestIndex = 0,
    auctionatorIngestCount = 0,
    auctionatorStageItems = nil,
    dbWarmQueue = {},
    dbWarmIndex = 1,
}

---------------------------------------------------------------------------
-- Map INVTYPE string to Enum.InventoryType for server-side pre-filtering
---------------------------------------------------------------------------
local INVTYPE_TO_ENUM = {
    INVTYPE_HEAD           = Enum.InventoryType and Enum.InventoryType.IndexHeadType,
    INVTYPE_NECK           = Enum.InventoryType and Enum.InventoryType.IndexNeckType,
    INVTYPE_SHOULDER       = Enum.InventoryType and Enum.InventoryType.IndexShoulderType,
    INVTYPE_BODY           = Enum.InventoryType and Enum.InventoryType.IndexBodyType,
    INVTYPE_CHEST          = Enum.InventoryType and Enum.InventoryType.IndexChestType,
    INVTYPE_ROBE           = Enum.InventoryType and Enum.InventoryType.IndexRobeType,
    INVTYPE_WAIST          = Enum.InventoryType and Enum.InventoryType.IndexWaistType,
    INVTYPE_LEGS           = Enum.InventoryType and Enum.InventoryType.IndexLegsType,
    INVTYPE_FEET           = Enum.InventoryType and Enum.InventoryType.IndexFeetType,
    INVTYPE_WRIST          = Enum.InventoryType and Enum.InventoryType.IndexWristType,
    INVTYPE_HAND           = Enum.InventoryType and Enum.InventoryType.IndexHandType,
    INVTYPE_FINGER         = Enum.InventoryType and Enum.InventoryType.IndexFingerType,
    INVTYPE_TRINKET        = Enum.InventoryType and Enum.InventoryType.IndexTrinketType,
    INVTYPE_CLOAK          = Enum.InventoryType and Enum.InventoryType.IndexCloakType,
    INVTYPE_WEAPON         = Enum.InventoryType and Enum.InventoryType.IndexWeaponType,
    INVTYPE_SHIELD         = Enum.InventoryType and Enum.InventoryType.IndexShieldType,
    INVTYPE_2HWEAPON       = Enum.InventoryType and Enum.InventoryType.Index2HweaponType,
    INVTYPE_WEAPONMAINHAND = Enum.InventoryType and Enum.InventoryType.IndexWeaponmainhandType,
    INVTYPE_WEAPONOFFHAND  = Enum.InventoryType and Enum.InventoryType.IndexWeaponoffhandType,
    INVTYPE_HOLDABLE       = Enum.InventoryType and Enum.InventoryType.IndexHoldableType,
    INVTYPE_RANGED         = Enum.InventoryType and Enum.InventoryType.IndexRangedType,
    INVTYPE_RANGEDRIGHT    = Enum.InventoryType and Enum.InventoryType.IndexRangedrightType,
    INVTYPE_THROWN         = Enum.InventoryType and Enum.InventoryType.IndexThrownType,
    INVTYPE_RELIC          = Enum.InventoryType and Enum.InventoryType.IndexRelicType,
    INVTYPE_TABARD         = Enum.InventoryType and Enum.InventoryType.IndexTabardType,
}

---------------------------------------------------------------------------
-- Utility & Canonical Forever Stat Parser
---------------------------------------------------------------------------
local function CleanString(text)
    if not text then return "" end
    text = string.gsub(text, "\194\160", " ")
    text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = string.gsub(text, "|r", "")
    text = string.gsub(text, "|H.-|h(.-)|h", "%1")
    text = string.gsub(text, "[ \t\r\n]+", " ")
    text = string.gsub(text, "^[ \t\r\n]*(.-)[ \t\r\n]*$", "%1")
    return text
end

local function ToNumber(str)
    return AGS.ParseNumber(str, false)
end

local function ToFloat(str)
    return AGS.ParseNumber(str, true)
end

local function AddStat(stats, key, amount)
    if not key or key == "" or not amount or amount == 0 then return end
    stats[key] = (stats[key] or 0) + amount
end

local STAT_CANONICAL_NAMES = {
    ["str"]                         = "strength",
    ["agi"]                         = "agility",
    ["sta"]                         = "stamina",
    ["int"]                         = "intellect",
    ["spi"]                         = "spirit",
    ["spell damage"]                = "spell power",
    ["spell dmg"]                   = "spell power",
    ["damage and healing spells"]   = "spell power",
    ["healing and spell damage"]    = "spell power",
    ["sp"]                          = "spell power",
    ["spell power"]                 = "spell power",
    ["healing"]                     = "healing",
    ["healing spells"]              = "healing",
    ["heal"]                        = "healing",
    ["attack power"]                = "attack power",
    ["ap"]                          = "attack power",
    ["ranged attack power"]         = "ranged attack power",
    ["rap"]                         = "ranged attack power",
    ["feral attack power"]          = "feral attack power",
    ["critical strike"]             = "crit",
    ["critical strike rating"]      = "crit",
    ["crit"]                        = "crit",
    ["spell critical strike"]       = "spell crit",
    ["spell critical strike rating"]= "spell crit",
    ["spell crit"]                  = "spell crit",
    ["hit"]                         = "hit",
    ["hit rating"]                  = "hit",
    ["spell hit"]                   = "spell hit",
    ["spell hit rating"]            = "spell hit",
    ["haste"]                       = "haste",
    ["haste rating"]                = "haste",
    ["spell haste"]                 = "spell haste",
    ["spell haste rating"]          = "spell haste",
    ["armor penetration"]           = "armor penetration",
    ["armor penetration rating"]    = "armor penetration",
    ["spell penetration"]           = "spell penetration",
    ["defense"]                     = "defense",
    ["defense rating"]              = "defense",
    ["dodge"]                       = "dodge",
    ["dodge rating"]                = "dodge",
    ["parry"]                       = "parry",
    ["parry rating"]                = "parry",
    ["block"]                       = "block",
    ["block rating"]                = "block",
    ["block value"]                 = "block value",
    ["shield block value"]          = "block value",
    ["expertise"]                   = "expertise",
    ["expertise rating"]            = "expertise",
    ["resilience"]                  = "resilience",
    ["resilience rating"]           = "resilience",
    ["mana per 5 sec"]              = "mp5",
    ["mana every 5 sec"]            = "mp5",
    ["mp5"]                         = "mp5",
    ["health per 5 sec"]            = "hp5",
    ["health every 5 sec"]          = "hp5",
    ["hp5"]                         = "hp5",
    ["all stats"]                   = "all stats",
    ["all resistances"]             = "all resistances",
    ["min damage"]                  = "min damage",
    ["min dmg"]                     = "min damage",
    ["minimum damage"]              = "min damage",
    ["max damage"]                  = "max damage",
    ["max dmg"]                     = "max damage",
    ["maximum damage"]              = "max damage",
    ["dps"]                         = "dps",
    ["weapon dps"]                  = "dps",
    ["speed"]                       = "speed",
    ["attack speed"]                = "speed",
    ["weapon speed"]                = "speed",
}

local function CanonicalizeStatName(rawName)
    local lower = string.lower(CleanString(rawName or ""))
    lower = string.gsub(lower, "%.+$", "")
    while string.sub(lower, -3) == "：" do
        lower = string.sub(lower, 1, -4)
    end
    lower = string.gsub(lower, "%.+$", "")
    lower = string.gsub(lower, "^[ \t\r\n]*(.-)[ \t\r\n]*$", "%1")
    if STAT_CANONICAL_NAMES[lower] then
        return STAT_CANONICAL_NAMES[lower]
    end
    if AGS.LocalizedStatAliases and AGS.LocalizedStatAliases[lower] then
        return AGS.LocalizedStatAliases[lower]
    end
    -- Normalize "X Spell Damage" / "X Damage" variants
    local school = string.match(lower, "^([A-Za-z]+)[ \t\r\n]+damage$")
    if school and school ~= "spell" then
        return school .. " spell damage"
    end
    return lower
end

-- Ordered most-specific first so combined lines aren't swallowed by generic rules
local EQUIP_STAT_RULES = {
    -- "+15 Healing Spells and +5 Damage Spells" (Classic random-enchant / enchant shorthand)
    { pattern = "^%+([%d,]+) [Hh]ealing [Ss]pells and %+([%d,]+) [Dd]amage [Ss]pells", fn = function(stats, v1, v2)
        AddStat(stats, "healing", ToNumber(v1))
        AddStat(stats, "spell power", ToNumber(v2))
    end },
    -- "Equip: Increases healing done by up to 9 and damage done by up to 3 for all magical spells and effects."
    { pattern = "[Ii]ncreases healing done by up to ([%d,]+) and damage done by up to ([%d,]+)", fn = function(stats, v1, v2)
        AddStat(stats, "healing", ToNumber(v1))
        AddStat(stats, "spell power", ToNumber(v2))
    end },
    -- "Equip: Increases damage and healing done by magical spells and effects by up to 6."
    { pattern = "[Ii]ncreases .-damage and healing .-by up to ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "spell power", ToNumber(v1))
    end },
    -- School spell damage: "Equip: Increases damage done by Fire spells and effects by up to 12."
    { pattern = "[Ii]ncreases damage done by (%a+) spells .-by up to ([%d,]+)", fn = function(stats, school, v1)
        AddStat(stats, string.lower(school) .. " spell damage", ToNumber(v1))
    end },
    -- Healing only: handles both "by spells and effects by up to X" and "by up to X for all magical spells and effects"
    { pattern = "[Ii]ncreases healing done .-by up to ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "healing", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases spell power by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "spell power", ToNumber(v1))
    end },
    -- Attack power variants
    { pattern = "%+([%d,]+) ranged [Aa]ttack [Pp]ower", fn = function(stats, v1)
        AddStat(stats, "ranged attack power", ToNumber(v1))
    end },
    { pattern = "%+([%d,]+) [Aa]ttack [Pp]ower in [Cc]at", fn = function(stats, v1)
        AddStat(stats, "feral attack power", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases attack power by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "attack power", ToNumber(v1))
    end },
    -- Crit / Hit / Haste (spell variants before generic)
    { pattern = "[Ii]mproves your chance to get a critical strike with spells by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "spell crit", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your spell critical strike rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "spell crit", ToNumber(v1))
    end },
    { pattern = "[Ii]mproves your chance to get a critical strike by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "crit", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your critical strike rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "crit", ToNumber(v1))
    end },
    { pattern = "[Ii]mproves your chance to hit with spells by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "spell hit", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your spell hit rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "spell hit", ToNumber(v1))
    end },
    { pattern = "[Ii]mproves your chance to hit by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "hit", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your hit rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "hit", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your spell casting speed by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "spell haste", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your spell haste rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "spell haste", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your attack speed by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "haste", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your .*haste rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "haste", ToNumber(v1))
    end },
    -- MP5 / HP5
    { pattern = "[Rr]estores ([%d,%.]+) mana per 5 sec", fn = function(stats, v1)
        AddStat(stats, "mp5", ToNumber(v1))
    end },
    { pattern = "[Rr]estores ([%d,%.]+) health per 5 sec", fn = function(stats, v1)
        AddStat(stats, "hp5", ToNumber(v1))
    end },
    -- Tank / Mitigation / Penetration
    { pattern = "[Ii]ncreased [Dd]efense %+([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "defense", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases defense rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "defense", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your chance to dodge.-by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "dodge", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your dodge rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "dodge", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your chance to parry.-by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "parry", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your parry rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "parry", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your chance to block.-by ([%d%.,]+)%%", fn = function(stats, v1)
        AddStat(stats, "block", ToFloat(v1))
    end },
    { pattern = "[Ii]ncreases your block rating by ([%d,%.]+)", fn = function(stats, v1)
        AddStat(stats, "block", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases the block value of your shield by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "block value", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your expertise.-by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "expertise", ToNumber(v1))
    end },
    { pattern = "[Dd]ecreases the magical resistances of your spell targets by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "spell penetration", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your spell penetration by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "spell penetration", ToNumber(v1))
    end },
    { pattern = "[Ii]ncreases your armor penetration rating by ([%d,]+)", fn = function(stats, v1)
        AddStat(stats, "armor penetration", ToNumber(v1))
    end },
    { pattern = "attacks ignore ([%d,]+) of your opponent's armor", fn = function(stats, v1)
        AddStat(stats, "armor penetration", ToNumber(v1))
    end },
}

local LOCALE_RULES = {}

local function EscapeLuaPattern(text)
    return (string.gsub(text, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"))
end

local function BuildPrefixRegex(globalKey)
    local tmpl = _G[globalKey]
    if type(tmpl) ~= "string" or tmpl == "" then return nil end
    local s = CleanString(tmpl)
    local before = string.match(s, "^(.-)%%s") or s
    if before == "" then return nil end
    if AGS.TemplateToPattern then
        local pat = AGS.TemplateToPattern(before, true)
        if pat then return string.sub(pat, 1, -2) end
    end
    return "^" .. EscapeLuaPattern(before)
end

local function MakeLocaleStatFn(kind)
    if kind == "dual_heal_sp" then
        return function(stats, v1, v2)
            AddStat(stats, "healing", ToNumber(v1))
            AddStat(stats, "spell power", ToNumber(v2))
        end
    elseif kind == "sp" then
        return function(stats, v1)
            AddStat(stats, "spell power", ToNumber(v1))
        end
    end
    return function(stats, v1)
        local val = (string.find(tostring(v1), "[%.,]%d%d?$")) and ToFloat(v1) or ToNumber(v1)
        AddStat(stats, kind, val)
    end
end

local ITEM_MOD_GLOBAL_STAT = {
    { "ITEM_MOD_SPELL_POWER",            "spell power" },
    { "ITEM_MOD_SPELL_DAMAGE_DONE",      "spell power" },
    { "ITEM_MOD_SPELL_HEALING_DONE",     "healing" },
    { "ITEM_MOD_ATTACK_POWER",           "attack power" },
    { "ITEM_MOD_RANGED_ATTACK_POWER",    "ranged attack power" },
    { "ITEM_MOD_FERAL_ATTACK_POWER",     "feral attack power" },
    { "ITEM_MOD_CRIT_SPELL_RATING",      "spell crit" },
    { "ITEM_MOD_CRIT_RATING",            "crit" },
    { "ITEM_MOD_HIT_SPELL_RATING",       "spell hit" },
    { "ITEM_MOD_HIT_RATING",             "hit" },
    { "ITEM_MOD_HASTE_SPELL_RATING",     "spell haste" },
    { "ITEM_MOD_HASTE_RATING",           "haste" },
    { "ITEM_MOD_MANA_REGENERATION",      "mp5" },
    { "ITEM_MOD_HEALTH_REGENERATION",    "hp5" },
    { "ITEM_MOD_DEFENSE_SKILL_RATING",   "defense" },
    { "ITEM_MOD_DODGE_RATING",           "dodge" },
    { "ITEM_MOD_PARRY_RATING",           "parry" },
    { "ITEM_MOD_BLOCK_RATING",           "block" },
    { "ITEM_MOD_BLOCK_VALUE",            "block value" },
    { "ITEM_MOD_EXPERTISE_RATING",       "expertise" },
    { "ITEM_MOD_SPELL_PENETRATION",      "spell penetration" },
    { "ITEM_MOD_ARMOR_PENETRATION_RATING","armor penetration" },
}

local function RebuildLocaleRules()
    if AGS.RefreshBlizzardAliases then AGS.RefreshBlizzardAliases() end

    local lr = {
        setPrefixes = { "^%(%d+%)%s*[Ss]et:", "^[Ss]et:" },
        equipPrefixes = { "^[Ee]quip:%s*" },
        usePrefixes = { "^[Uu]se:%s*" },
        procTerms = {
            "chance on ", "have a chance", "has a [%d%% ]*chance",
            "chance to increase", "chance to restore", "for %d+ sec",
        },
        ilvlPatterns = { "^Item Level (%d+)$" },
        reqLvlPatterns = { "^Requires Level (%d+)$" },
        armorPatterns = { "^([%d,%. ]+) Armor$" },
        blockPatterns = { "^([%d,%. ]+) Block$" },
        dmgPatterns = {},
        dpsPatterns = { "%(([%d%.,]+) damage per second%)" },
        speedPatterns = { "^Speed ([%d%.,]+)$" },
        equipRules = {},
        allStatsPatterns = {},
        allResPatterns = {},
        randomEnchantTexts = {
            ["<random enchantment>"] = true,
            ["<random additional stats>"] = true,
        },
        retrievingText = nil,
    }

    local randEnch = _G["ITEM_RANDOM_ENCHANT"]
    if type(randEnch) == "string" and randEnch ~= "" then
        lr.randomEnchantTexts[string.lower(CleanString(randEnch))] = true
    end
    local retrInfo = _G["RETRIEVING_ITEM_INFO"]
    if type(retrInfo) == "string" and retrInfo ~= "" then
        lr.retrievingText = string.lower(CleanString(retrInfo))
    end

    local setGrayPat = BuildPrefixRegex("ITEM_SET_BONUS_GRAY")
    if setGrayPat then table.insert(lr.setPrefixes, setGrayPat) end
    local setPat = BuildPrefixRegex("ITEM_SET_BONUS")
    if setPat then table.insert(lr.setPrefixes, setPat) end

    local eqTrig = _G["ITEM_SPELL_TRIGGER_ONEQUIP"]
    if type(eqTrig) == "string" and eqTrig ~= "" then
        table.insert(lr.equipPrefixes, "^" .. EscapeLuaPattern(CleanString(eqTrig)) .. "%s*")
    end
    local useTrig = _G["ITEM_SPELL_TRIGGER_ONUSE"]
    if type(useTrig) == "string" and useTrig ~= "" then
        table.insert(lr.usePrefixes, "^" .. EscapeLuaPattern(CleanString(useTrig)) .. "%s*")
    end
    local procTrig = _G["ITEM_SPELL_TRIGGER_ONPROC"]
    if type(procTrig) == "string" and procTrig ~= "" then
        table.insert(lr.procTerms, string.lower(CleanString(procTrig)))
    end

    if AGS.TemplateToPattern then
        local pIlvl = AGS.TemplateToPattern(_G["ITEM_LEVEL"], true)
        if pIlvl then table.insert(lr.ilvlPatterns, 1, pIlvl) end
        local pReq = AGS.TemplateToPattern(_G["ITEM_MIN_LEVEL"], true)
        if pReq then table.insert(lr.reqLvlPatterns, 1, pReq) end
        local pArmor = AGS.TemplateToPattern(_G["ARMOR_TEMPLATE"], false)
        if pArmor then table.insert(lr.armorPatterns, 1, pArmor) end
        local pBlock = AGS.TemplateToPattern(_G["SHIELD_BLOCK_TEMPLATE"], false)
        if pBlock then table.insert(lr.blockPatterns, 1, pBlock) end
        local pDmg = AGS.TemplateToPattern(_G["DAMAGE_TEMPLATE"], false)
        if pDmg then table.insert(lr.dmgPatterns, pDmg) end
        local dmgSchoolTmpl = _G["DAMAGE_TEMPLATE_WITH_SCHOOL"]
        if type(dmgSchoolTmpl) == "string" and dmgSchoolTmpl ~= "" then
            local s = CleanString(dmgSchoolTmpl)
            if string.find(s, "%%3%$s") then
                s = string.gsub(s, "%%3%$s", "__SCH__")
                s = string.gsub(s, "%%%d+%$s", "__NUM__")
            else
                local n = 0
                s = string.gsub(s, "%%s", function()
                    n = n + 1
                    return (n <= 2) and "__NUM__" or "__SCH__"
                end)
            end
            s = EscapeLuaPattern(s)
            s = string.gsub(s, "__NUM__", function() return "([%d%., ]+)" end)
            s = string.gsub(s, "__SCH__", ".-")
            table.insert(lr.dmgPatterns, "^" .. s .. "$")
        end
        local pDps = AGS.TemplateToPattern(_G["DPS_TEMPLATE"], true)
        if pDps then table.insert(lr.dpsPatterns, 1, string.sub(pDps, 2, -2)) end
    end

    local speedWord = _G["SPEED"]
    if type(speedWord) == "string" and speedWord ~= "" then
        table.insert(lr.speedPatterns, 1, "^" .. EscapeLuaPattern(CleanString(speedWord)) .. "%s*([%d%.,]+)$")
    end

    local locData = AGS.GetLocaleTooltipData and AGS.GetLocaleTooltipData() or nil
    if locData then
        if locData.equipPrefix then
            if type(locData.equipPrefix) == "table" then
                for _, p in ipairs(locData.equipPrefix) do table.insert(lr.equipPrefixes, p) end
            else
                table.insert(lr.equipPrefixes, locData.equipPrefix)
            end
        end
        if locData.usePrefix then
            if type(locData.usePrefix) == "table" then
                for _, p in ipairs(locData.usePrefix) do table.insert(lr.usePrefixes, p) end
            else
                table.insert(lr.usePrefixes, locData.usePrefix)
            end
        end
        if locData.procTerms then
            for _, term in ipairs(locData.procTerms) do
                table.insert(lr.procTerms, term)
            end
        end
        if locData.allStats then
            for _, p in ipairs(locData.allStats) do table.insert(lr.allStatsPatterns, p) end
        end
        if locData.allRes then
            for _, p in ipairs(locData.allRes) do table.insert(lr.allResPatterns, p) end
        end
        if locData.rules then
            for _, r in ipairs(locData.rules) do
                if r[1] and r[2] then
                    table.insert(lr.equipRules, { pattern = r[1], fn = MakeLocaleStatFn(r[2]) })
                end
            end
        end
    end

    -- Auto-compiled Blizzard ITEM_MOD_* patterns (works across all 11 official locales)
    if AGS.TemplateToPattern then
        for _, entry in ipairs(ITEM_MOD_GLOBAL_STAT) do
            local tmpl = _G[entry[1]]
            if type(tmpl) == "string" and tmpl ~= "" then
                local pat = AGS.TemplateToPattern(tmpl, false)
                if pat then
                    table.insert(lr.equipRules, { pattern = string.sub(pat, 2, -2), fn = MakeLocaleStatFn(entry[2]) })
                end
            end
        end
    end

    for _, r in ipairs(EQUIP_STAT_RULES) do
        table.insert(lr.equipRules, r)
    end

    LOCALE_RULES = lr
end

RebuildLocaleRules()

local function MatchesAny(text, patterns)
    for _, pat in ipairs(patterns) do
        local a, b = string.match(text, pat)
        if a then return a, b end
    end
    return nil
end

local function StripFirstPrefix(text, prefixes)
    for _, pat in ipairs(prefixes) do
        local stripped, n = string.gsub(text, pat, "", 1)
        if n > 0 then return stripped, true end
    end
    return text, false
end

local function ParseLine(leftText, rightText, parsed)
    leftText = CleanString(leftText)
    rightText = CleanString(rightText)

    if leftText ~= "" then
        local lowerLeft = string.lower(leftText)
        local retrGlobal = _G["RETRIEVING_ITEM_INFO"]
        if (LOCALE_RULES.retrievingText and lowerLeft == LOCALE_RULES.retrievingText)
            or (type(retrGlobal) == "string" and retrGlobal ~= "" and lowerLeft == string.lower(CleanString(retrGlobal)))
            or lowerLeft == "retrieving item information" then
            parsed.isRetrieving = true
            return
        end
        if LOCALE_RULES.randomEnchantTexts and LOCALE_RULES.randomEnchantTexts[lowerLeft] then
            parsed.hasRandomEnchant = true
            table.insert(parsed.allLines, leftText)
            return
        end

        local isSetBonus = MatchesAny(leftText, LOCALE_RULES.setPrefixes) ~= nil
            or MatchesAny(lowerLeft, LOCALE_RULES.setPrefixes) ~= nil

        if not isSetBonus then
            table.insert(parsed.allLines, leftText)

            local ilvlMatch = MatchesAny(leftText, LOCALE_RULES.ilvlPatterns)
            if ilvlMatch then parsed.ilvl = ToNumber(ilvlMatch) end

            local reqMatch = MatchesAny(leftText, LOCALE_RULES.reqLvlPatterns)
            if reqMatch then parsed.reqLevel = ToNumber(reqMatch) end

            local armor = MatchesAny(leftText, LOCALE_RULES.armorPatterns)
            if armor then
                parsed.armor = ToNumber(armor)
            end

            local block = MatchesAny(leftText, LOCALE_RULES.blockPatterns)
            if block then
                parsed.block = ToNumber(block)
            end

            local minDmg, maxDmg = MatchesAny(leftText, LOCALE_RULES.dmgPatterns)
            if not minDmg then
                minDmg, maxDmg = string.match(leftText, "^([%d,]+)%s*%-%s*([%d,]+)%s+.-Damage")
                if not minDmg and string.find(leftText, "Damage") then
                    minDmg, maxDmg = string.match(leftText, "^([%d,]+)%s*%-%s*([%d,]+)")
                end
            end
            if minDmg and maxDmg then
                parsed.dmgMin = ToNumber(minDmg)
                parsed.dmgMax = ToNumber(maxDmg)
            end

            local dps = MatchesAny(leftText, LOCALE_RULES.dpsPatterns)
            if dps then
                parsed.dps = ToFloat(dps)
            end

            local strippedEquip, isEquipLine = StripFirstPrefix(leftText, LOCALE_RULES.equipPrefixes)
            local _, isUseLine = StripFirstPrefix(leftText, LOCALE_RULES.usePrefixes)
            local isProcLine = false
            for _, term in ipairs(LOCALE_RULES.procTerms) do
                if string.find(lowerLeft, term, 1, not string.find(term, "[%%^%$]")) then
                    isProcLine = true
                    break
                end
            end

            -- Try verbose Forever/Classic Equip rules before generic +X Stat (skip Use:/proc/set bonuses)
            local consumedEquipStat = false
            if not isUseLine and not isProcLine then
                for _, rule in ipairs(LOCALE_RULES.equipRules) do
                    local a, b = string.match(leftText, rule.pattern)
                    if not a and isEquipLine then
                        a, b = string.match(strippedEquip, rule.pattern)
                    end
                    if a then
                        rule.fn(parsed.stats, a, b)
                        consumedEquipStat = true
                        break
                    end
                end

                if not consumedEquipStat then
                    local allStatVal = MatchesAny(string.lower(strippedEquip), LOCALE_RULES.allStatsPatterns)
                    if allStatVal then
                        AddStat(parsed.stats, "all stats", ToNumber(allStatVal))
                        if isEquipLine then consumedEquipStat = true end
                    end
                end
                if not consumedEquipStat then
                    local allResVal = MatchesAny(string.lower(strippedEquip), LOCALE_RULES.allResPatterns)
                    if allResVal then
                        AddStat(parsed.stats, "all resistances", ToNumber(allResVal))
                        if isEquipLine then consumedEquipStat = true end
                    end
                end

                if not consumedEquipStat then
                    local statValue, statName = string.match(strippedEquip, "^%+([%d,%.]+)%%?[ \t\r\n]*(.+)$")
                    if not statValue then
                        -- Handle reversed suffix form e.g. "Stamina +5", "체력 +5"
                        local revName, revVal = string.match(strippedEquip, "^(.-)[ \t\r\n]*:?[ \t\r\n]*%+([%d,%.]+)%%?$")
                        if revName and string.sub(revName, -3) == "：" then
                            revName = string.gsub(string.sub(revName, 1, -4), "^[ \t\r\n]*(.-)[ \t\r\n]*$", "%1")
                        end
                        if revName and revName ~= "" then
                            local revLower = string.lower(revName)
                            local knownAlias = STAT_CANONICAL_NAMES[revLower]
                                or (AGS.LocalizedStatAliases and AGS.LocalizedStatAliases[revLower])
                            if knownAlias or (AGS.Locale == "enUS" and string.match(revName, "^[A-Za-z \t\r\n]+$")) then
                                statName, statValue = revName, revVal
                            end
                        end
                    end
                    if statValue and statName then
                        local canonical = CanonicalizeStatName(statName)
                        AddStat(parsed.stats, canonical, ToFloat(string.gsub(statValue, "%.+$", "")))
                        if isEquipLine then
                            consumedEquipStat = true
                        end
                    end
                end
            end

            -- Only show non-stat procs/uses in green effects pills so cards stay clean
            if not consumedEquipStat and (isEquipLine or isUseLine or isProcLine) then
                table.insert(parsed.effects, leftText)
            end
        end
    end

    if rightText ~= "" then
        table.insert(parsed.allLines, rightText)
        local speed = MatchesAny(rightText, LOCALE_RULES.speedPatterns)
        if speed then
            parsed.speed = ToFloat(speed)
        end
    end
end

-- Expose parser & alias resolver so UI pills and self-checks can reuse them
AGS.CanonicalizeStatName = CanonicalizeStatName
AGS.ParseLine = ParseLine

---------------------------------------------------------------------------
-- Tooltip Parser (Modern C_TooltipInfo with GameTooltip fallback)
---------------------------------------------------------------------------
local function IsRedRGB(r, g, b)
    return r and g and b and (r > 0.85 and g < 0.35 and b < 0.35)
end

local function GetTooltipColorRGB(c)
    if not c then return nil end
    if c.GetRGB then return c:GetRGB() end
    return c.r, c.g, c.b
end

local function RecordRedTooltipText(text, isRight, parsed)
    if not text or text == "" then return end
    local trimmed = text:match("^[ \t\r\n]*(.-)[ \t\r\n]*$")
    if trimmed == "" then return end
    local u = parsed.unusable
    for _, existing in ipairs(u.reasons) do
        if existing == trimmed then return end
    end
    table.insert(u.reasons, trimmed)
    local cleaned = CleanString(trimmed)
    local lower = string.lower(cleaned)
    if MatchesAny(cleaned, LOCALE_RULES.reqLvlPatterns) or string.find(lower, "requires level", 1, true) then
        u.level = true
    elseif isRight then
        u.subType = true
    elseif not u.other then
        u.other = trimmed
    end
end

local function NewParsedRecord(ilvl)
    return {
        armor = 0, block = 0,
        dps = 0, dmgMin = 0, dmgMax = 0, speed = 0,
        ilvl = ilvl or 0, reqLevel = 0,
        stats = {},
        effects = {},
        allLines = {},
        unusable = { level = false, subType = false, other = nil, reasons = {} },
        itemLink = nil,
        hasRandomEnchant = false,
        isRetrieving = false,
    }
end

local function PopulateParsedFromTooltipData(data, parsed)
    if not data or not data.lines then return false end
    parsed.itemLink = data.hyperlink
    for _, line in ipairs(data.lines) do
        ParseLine(line.leftText, line.rightText, parsed)
        if IsRedRGB(GetTooltipColorRGB(line.leftColor)) then
            RecordRedTooltipText(line.leftText, false, parsed)
        end
        if IsRedRGB(GetTooltipColorRGB(line.rightColor)) then
            RecordRedTooltipText(line.rightText, true, parsed)
        end
    end
    return true
end

local function PopulateParsedFromScanTip(parsed)
    local _, link = scanTip:GetItem()
    parsed.itemLink = link

    for i = 1, scanTip:NumLines() do
        local leftLine = _G["FGS_ScanTipTextLeft"..i]
        local rightLine = _G["FGS_ScanTipTextRight"..i]
        local lText = leftLine and leftLine:GetText()
        local rText = rightLine and rightLine:GetText()
        ParseLine(lText, rText, parsed)
        if leftLine and leftLine.GetTextColor and IsRedRGB(leftLine:GetTextColor()) then
            RecordRedTooltipText(lText, false, parsed)
        end
        if rightLine and rightLine.GetTextColor and IsRedRGB(rightLine:GetTextColor()) then
            RecordRedTooltipText(rText, true, parsed)
        end
    end
end

local function GetItemKeyRequiredLevel(itemKey)
    if not itemKey then return 0 end
    if itemKey.requiredLevel and itemKey.requiredLevel > 0 then
        return itemKey.requiredLevel
    end
    if C_AuctionHouse and C_AuctionHouse.GetItemKeyRequiredLevel then
        return C_AuctionHouse.GetItemKeyRequiredLevel(itemKey) or 0
    end
    return 0
end
AGS.GetItemKeyRequiredLevel = GetItemKeyRequiredLevel

local function ParseItemKeyTooltip(itemKey)
    local parsed = NewParsedRecord(itemKey.itemLevel or 0)
    local reqLvl = GetItemKeyRequiredLevel(itemKey)

    if C_TooltipInfo and C_TooltipInfo.GetItemKey then
        local data = C_TooltipInfo.GetItemKey(itemKey.itemID, itemKey.itemLevel or 0, itemKey.itemSuffix or 0, reqLvl)
        if PopulateParsedFromTooltipData(data, parsed) then
            return parsed
        end
    end

    -- Fallback to hidden GameTooltip
    scanTip:ClearLines()
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    if scanTip.SetItemKey then
        scanTip:SetItemKey(itemKey.itemID, itemKey.itemLevel or 0, itemKey.itemSuffix or 0, reqLvl)
    else
        scanTip:SetItemByID(itemKey.itemID)
    end
    PopulateParsedFromScanTip(parsed)

    return parsed
end

local function ParseHyperlinkTooltip(itemLink, baseIlvl)
    local parsed = NewParsedRecord(baseIlvl or 0)
    if not itemLink or itemLink == "" then return parsed end

    if C_TooltipInfo and C_TooltipInfo.GetHyperlink then
        local data = C_TooltipInfo.GetHyperlink(itemLink)
        if PopulateParsedFromTooltipData(data, parsed) then
            return parsed
        end
    end

    scanTip:ClearLines()
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:SetHyperlink(itemLink)
    PopulateParsedFromScanTip(parsed)

    return parsed
end

---------------------------------------------------------------------------
-- Settings & Pawn Integration (OptionalDependency + 2-Tier O(1) Cache)
---------------------------------------------------------------------------
local PAWN_ITEM_CACHE_MAX = 15000
local pawnItemDataCache = {}
local pawnItemDataCount = 0
local pawnUpgradeCache = {}
local pawnHooked = false
local ExtractVariantKey -- forward declaration (defined below in Item DB section)

local function GetSettings()
    local s = _G["ForeverGearScannerSettings"]
    if type(s) ~= "table" then
        s = { enablePawn = true, refreshPricesOnSearch = false }
        _G["ForeverGearScannerSettings"] = s
    end
    if s.enablePawn == nil then
        s.enablePawn = true
    end
    if s.refreshPricesOnSearch == nil then
        s.refreshPricesOnSearch = false
    end
    return s
end
AGS.GetSettings = GetSettings

function AGS:IsPawnInstalled()
    return (PawnIsReady and PawnIsReady() and PawnGetItemData and PawnIsItemAnUpgrade) and true or false
end

function AGS:HasPawn()
    if GetSettings().enablePawn == false then return false end
    return self:IsPawnInstalled()
end

local function ClearPawnUpgradeCache()
    pawnUpgradeCache = {}
end

local function ClearPawnScaleValues()
    pawnUpgradeCache = {}
    for _, itemData in pairs(pawnItemDataCache) do
        if type(itemData) == "table" then
            itemData.Values = nil
        end
    end
end

local function ClearAllPawnCaches()
    pawnItemDataCache = {}
    pawnItemDataCount = 0
    pawnUpgradeCache = {}
end

local function TryHookPawn()
    if pawnHooked or not hooksecurefunc then return end
    if not (PawnGetItemData and PawnIsItemAnUpgrade) then return end
    pawnHooked = true
    for _, fnName in ipairs({ "PawnInvalidateBestItems", "PawnInvalidateBestItemsForScale", "PawnCheckInventoryForUpgrades" }) do
        if type(_G[fnName]) == "function" then
            hooksecurefunc(fnName, ClearPawnUpgradeCache)
        end
    end
    if type(_G["PawnClearCacheValuesOnly"]) == "function" then
        hooksecurefunc("PawnClearCacheValuesOnly", ClearPawnScaleValues)
    end
    if type(_G["PawnClearCache"]) == "function" then
        hooksecurefunc("PawnClearCache", ClearAllPawnCaches)
    end
end

function AGS:GetVisiblePawnScales()
    local scales = {}
    if not self:HasPawn() or not PawnGetAllScalesEx then return scales end
    local ok, allScales = pcall(PawnGetAllScalesEx)
    if not ok or not allScales then return scales end
    for _, s in ipairs(allScales) do
        if s.IsVisible and s.Name then
            table.insert(scales, {
                name = s.Name,
                localizedName = s.LocalizedName or s.Name,
            })
        end
    end
    return scales
end

local function PickPawnUpgrade(upgradesByScale, targetScale)
    if not upgradesByScale then return 0, nil, nil end
    if targetScale then
        local entry = upgradesByScale[targetScale]
        if entry then
            return entry.pct, entry.scale, entry.existing
        end
        return 0, nil, nil
    end
    local bestPct, bestScale, bestExisting = 0, nil, nil
    for _, entry in pairs(upgradesByScale) do
        if entry.pct > bestPct then
            bestPct = entry.pct
            bestScale = entry.scale
            bestExisting = entry.existing
        end
    end
    return bestPct, bestScale, bestExisting
end

local function EvaluatePawnUpgrade(itemLink, itemID)
    if not AGS:HasPawn() then
        return 0, nil, nil, nil
    end
    local linkToCheck = itemLink or (itemID and ("item:" .. itemID))
    if not linkToCheck then return 0, nil, nil, nil end

    local vkey = (ExtractVariantKey and ExtractVariantKey(linkToCheck)) or (itemID and tostring(itemID)) or linkToCheck

    -- Tier 2: O(1) upgrade-result cache (cleared on equip/inventory/scale changes)
    local cachedUp = pawnUpgradeCache[vkey]
    if cachedUp ~= nil then
        if cachedUp == false then return 0, nil, nil, nil end
        local pct, scale, existing = PickPawnUpgrade(cachedUp, AGS.Filters.pawnScale)
        return pct, scale, existing, cachedUp
    end

    -- Tier 1: O(1) Pawn ItemData cache (survives gear equips; bypasses Pawn's 300-slot linear FIFO)
    local itemData = pawnItemDataCache[vkey]
    if itemData == false then
        pawnUpgradeCache[vkey] = false
        return 0, nil, nil, nil
    end
    if itemData == nil then
        local ok, data = pcall(PawnGetItemData, linkToCheck)
        if not ok then return 0, nil, nil, nil end
        if data then
            -- shortcut: full reset at 15k entries avoids LRU overhead; upgrade to LRU if realm gear variants exceed 15k in one session
            if pawnItemDataCount >= PAWN_ITEM_CACHE_MAX then
                pawnItemDataCache = {}
                pawnItemDataCount = 0
            end
            pawnItemDataCache[vkey] = data
            pawnItemDataCount = pawnItemDataCount + 1
            itemData = data
        else
            -- Only cache negative nil when WoW's item cache already has the item (genuine zero-stat item)
            if C_Item and C_Item.GetItemInfo and select(2, C_Item.GetItemInfo(linkToCheck)) ~= nil then
                pawnItemDataCache[vkey] = false
                pawnUpgradeCache[vkey] = false
            end
            return 0, nil, nil, nil
        end
    end

    local okUp, upgradeTable = pcall(PawnIsItemAnUpgrade, itemData)
    if not okUp or not upgradeTable or #upgradeTable == 0 then
        pawnUpgradeCache[vkey] = false
        return 0, nil, nil, nil
    end

    local byScale = {}
    for _, entry in ipairs(upgradeTable) do
        local key = entry.ScaleName or entry.LocalizedScaleName
        if key then
            byScale[key] = {
                pct = (entry.PercentUpgrade or 0) * 100,
                scale = entry.LocalizedScaleName or entry.ScaleName,
                existing = entry.ExistingItemLink,
            }
        end
    end
    if next(byScale) == nil then
        pawnUpgradeCache[vkey] = false
        return 0, nil, nil, nil
    end
    pawnUpgradeCache[vkey] = byScale
    local pct, scale, existing = PickPawnUpgrade(byScale, AGS.Filters.pawnScale)
    return pct, scale, existing, byScale
end

function AGS:SetPawnEnabled(enabled)
    local s = GetSettings()
    s.enablePawn = enabled and true or false
    if not s.enablePawn then
        self.Filters.upgradesOnly = false
        self.Filters.pawnScale = nil
        if self.SortKey == "pawn" then
            self.SortKey = "buyout"
            self.SortDescending = false
        end
        for _, item in ipairs(self.RawResults) do
            item.pawnUpgrade = 0
            item.pawnScale = nil
            item.pawnExisting = nil
            item.pawnUpgrades = nil
        end
    elseif self:HasPawn() then
        ClearPawnUpgradeCache()
        for _, item in ipairs(self.RawResults) do
            local pct, scale, existing, byScale = EvaluatePawnUpgrade(item.resolvedItemLink or item.sampleLink or item.link, item.itemID)
            item.pawnUpgrade = pct
            item.pawnScale = scale
            item.pawnExisting = existing
            item.pawnUpgrades = byScale
        end
    end
    if self.UI and self.UI.RefreshPawnControls then
        self.UI:RefreshPawnControls()
    end
    self:RebuildResults()
end

function AGS:RebuildResults()
    local filtered = {}
    local maxBuyout = self.Filters.maxBuyout or 0
    for _, item in ipairs(self.RawResults) do
        local priceOK = (item.buyoutPrice or 0) > 0 and (maxBuyout <= 0 or item.buyoutPrice <= maxBuyout)
        if priceOK and (not self.Filters.upgradesOnly or (item.pawnUpgrade or 0) > 0) then
            table.insert(filtered, item)
        end
    end
    self.Results = filtered
    self:SortResults()
end

function AGS:SetPawnScale(scaleName)
    self.Filters.pawnScale = scaleName
    for _, item in ipairs(self.RawResults) do
        local pct, scale, existing = PickPawnUpgrade(item.pawnUpgrades, scaleName)
        item.pawnUpgrade = pct
        item.pawnScale = scale
        item.pawnExisting = existing
    end
    self:RebuildResults()
end

---------------------------------------------------------------------------
-- Client-side Filter
---------------------------------------------------------------------------
local function ResolveStatValue(parsed, statQuery)
    local canonical = CanonicalizeStatName(statQuery)
    if canonical == "dps" then return (parsed.dps and parsed.dps > 0) and parsed.dps or nil end
    if canonical == "speed" then return (parsed.speed and parsed.speed > 0) and parsed.speed or nil end
    if canonical == "min damage" then return (parsed.dmgMin and parsed.dmgMin > 0) and parsed.dmgMin or nil end
    if canonical == "max damage" then return (parsed.dmgMax and parsed.dmgMax > 0) and parsed.dmgMax or nil end
    local val = parsed.stats[canonical]
    if val then return val end
    if canonical == "healing" and parsed.stats["spell power"] then
        return parsed.stats["spell power"]
    end
    return nil
end

local function SlotMatchesFilter(invTypeFilter, itemSlot, classID, subClassID)
    if not invTypeFilter or invTypeFilter == "" then return true end
    if invTypeFilter == "SLOT_WAND" then
        local wandSub = Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Wand
        return classID == Enum.ItemClass.Weapon and (not wandSub or subClassID == wandSub)
    elseif invTypeFilter == "INVTYPE_CHEST" then
        return itemSlot == "INVTYPE_CHEST" or itemSlot == "INVTYPE_ROBE"
    elseif invTypeFilter == "INVTYPE_RANGED" then
        return itemSlot == "INVTYPE_RANGED" or itemSlot == "INVTYPE_RANGEDRIGHT"
    elseif invTypeFilter == "INVTYPE_WEAPON" then
        return itemSlot == "INVTYPE_WEAPON" or itemSlot == "INVTYPE_WEAPONMAINHAND" or itemSlot == "INVTYPE_WEAPONOFFHAND"
    elseif invTypeFilter == "INVTYPE_WEAPONMAINHAND" then
        return itemSlot == "INVTYPE_WEAPONMAINHAND" or itemSlot == "INVTYPE_WEAPON"
    elseif invTypeFilter == "INVTYPE_WEAPONOFFHAND" then
        return itemSlot == "INVTYPE_WEAPONOFFHAND" or itemSlot == "INVTYPE_WEAPON"
    end
    return itemSlot == invTypeFilter
end

local function PassesBaseFilter(item, ignoreUpgradesOnly)
    local fl = AGS.Filters

    -- Gear-only: reject items without an equipment slot
    local itemSlot = item.equipSlot or ""
    if itemSlot == "" or itemSlot == "INVTYPE_NON_EQUIP" or itemSlot == "INVTYPE_BAG" then return false end

    -- Quality filter
    if fl.qualityIndex and fl.qualityIndex > 0 then
        local requiredQuality = fl.qualityIndex - 1
        if (item.quality or 0) < requiredQuality then return false end
    end

    -- Slot filter
    if fl.invTypeFilter and fl.invTypeFilter ~= "" then
        if not SlotMatchesFilter(fl.invTypeFilter, itemSlot, item.classID, item.subClassID) then
            return false
        end
    end

    -- Required level safeguard
    if fl.minLevel > 0 and (item.reqLevel or 0) < fl.minLevel then return false end
    if fl.maxLevel > 0 and (item.reqLevel or 0) > fl.maxLevel then return false end

    -- Price filter (require buyable price)
    if item.buyoutPrice <= 0 then return false end
    if fl.maxBuyout > 0 and item.buyoutPrice > fl.maxBuyout then return false end

    -- Pawn Upgrades Only filter
    if not ignoreUpgradesOnly and fl.upgradesOnly and (item.pawnUpgrade or 0) <= 0 then return false end

    -- Tooltip-based non-stat filters
    local p = item.parsed
    if fl.minArmor > 0 and (p.armor or 0) < fl.minArmor then return false end
    if fl.maxArmor > 0 and ((p.armor or 0) <= 0 or p.armor > fl.maxArmor) then return false end

    if fl.minDPS > 0 and (p.dps or 0) < fl.minDPS then return false end
    if fl.maxDPS > 0 and ((p.dps or 0) <= 0 or p.dps > fl.maxDPS) then return false end

    if fl.minSpeed > 0 and (p.speed or 0) < fl.minSpeed then return false end
    if fl.maxSpeed > 0 and ((p.speed or 0) <= 0 or p.speed > fl.maxSpeed) then return false end

    if fl.minDamage > 0 or fl.maxDamage > 0 then
        local wMin = p.dmgMin or 0
        local wMax = p.dmgMax or 0
        if fl.minDamage > 0 and wMax < fl.minDamage then return false end
        if fl.maxDamage > 0 and (wMax <= 0 or wMin > fl.maxDamage) then return false end
    end

    return true
end

local function MatchesSingleStatFilter(p, statF)
    local val = ResolveStatValue(p, statF.name)
    if val then
        return (statF.min == 0 or val >= statF.min) and (statF.max == 0 or val <= statF.max)
    elseif statF.min == 0 and statF.max == 0 then
        local needle = string.lower(statF.name)
        for _, line in ipairs(p.allLines) do
            if string.find(string.lower(line), needle, 1, true) then
                return true
            end
        end
    end
    return false
end

local function PassesStatFilters(item)
    local p = item.parsed
    -- Stat filters (canonical + aliases + raw text fallback)
    for _, statF in ipairs(AGS.Filters.stats) do
        if not MatchesSingleStatFilter(p, statF) then return false end
    end

    return true
end

local function PassesFilter(item, ignoreUpgradesOnly)
    return PassesBaseFilter(item, ignoreUpgradesOnly) and PassesStatFilters(item)
end

---------------------------------------------------------------------------
-- Build Item Record from BrowseResultInfo
---------------------------------------------------------------------------
local function BuildUnusableState(parsed, itemSubType, finalReqLevel)
    local u = parsed.unusable or { level = false, subType = false, other = nil, reasons = {} }
    local playerLevel = (UnitLevel and UnitLevel("player")) or 999
    if finalReqLevel > 0 and playerLevel < finalReqLevel then
        u.level = true
    end
    if u.other and itemSubType and itemSubType ~= "" and string.find(string.lower(u.other), string.lower(itemSubType), 1, true) then
        u.subType = true
        u.other = nil
    end
    u.any = (u.level or u.subType or (u.other ~= nil) or (#u.reasons > 0)) and true or false
    return u
end

---------------------------------------------------------------------------
-- Persistent Equipment Link Cache (Survives /reload, TTL-pruned)
---------------------------------------------------------------------------
local memoryRealmCache = nil
local memoryItemDB = nil
local sessionUnusableCache = {}
local sessionSubTypeUnusable = {}

local function GetNowEpoch()
    return (time and time()) or math.floor((GetTime and GetTime()) or 0)
end

local function GetCharKey()
    local pname = (UnitName and UnitName("player")) or "player"
    local realm = (GetRealmName and GetRealmName()) or "Default"
    return tostring(pname) .. "@" .. tostring(realm)
end

local function GetItemDBBuildKey()
    local build, iface = "0", 16001
    if GetBuildInfo then
        local v, b, _, t = GetBuildInfo()
        build = b or v or "0"
        iface = t or 16001
    end
    return tostring(iface) .. ":" .. tostring(build) .. ":" .. tostring(AGS.Locale or "enUS")
end

local function SplitItemPayload(itemLink)
    if not itemLink or itemLink == "" then return nil end
    local payload = string.match(itemLink, "|Hitem:([^|]+)|h") or string.match(itemLink, "^item:(.+)")
    if not payload or payload == "" then return nil end
    local parts = {}
    local pos = 1
    local len = string.len(payload)
    while true do
        local colon = string.find(payload, ":", pos, true)
        if colon then
            table.insert(parts, string.sub(payload, pos, colon - 1))
            pos = colon + 1
        else
            table.insert(parts, string.sub(payload, pos, len))
            break
        end
    end
    return parts
end

-- Normalize an itemLink into a deterministic stat-bearing key (itemID + suffixID + sorted bonusIDs + modifiers),
-- stripping per-auction uniqueID, linkLevel, and specID noise so identical rolls share 1 DB record.
ExtractVariantKey = function(itemLink)
    local parts = SplitItemPayload(itemLink)
    if not parts or not parts[1] or parts[1] == "" then return nil end
    local itemID = parts[1]
    local suffix = parts[7] or ""
    if suffix == "0" then suffix = "" end

    local numBonus = tonumber(parts[13]) or 0
    local bonusTail = ""
    if numBonus > 0 then
        local bonuses = {}
        for i = 1, numBonus do
            local b = parts[13 + i]
            if b and b ~= "" then table.insert(bonuses, b) end
        end
        if #bonuses > 0 then
            table.sort(bonuses)
            bonusTail = table.concat(bonuses, ",")
        end
    end

    local modStart = 14 + numBonus
    local numMods = tonumber(parts[modStart]) or 0
    local modTail = ""
    if numMods > 0 then
        local mods = {}
        for i = 1, numMods * 2 do
            local m = parts[modStart + i]
            if m and m ~= "" then table.insert(mods, m) end
        end
        if #mods > 0 then
            modTail = table.concat(mods, ",")
        end
    end

    if suffix == "" and bonusTail == "" and modTail == "" then
        return itemID
    end
    return itemID .. ":" .. suffix .. ":" .. bonusTail .. ":" .. modTail
end
AGS.ExtractVariantKey = ExtractVariantKey

local function GetItemDB()
    local buildKey = GetItemDBBuildKey()
    local db = _G["ForeverGearScannerItemDB"]
    if type(db) ~= "table" or db.version ~= ITEM_DB_VERSION or db.build ~= buildKey then
        db = { version = ITEM_DB_VERSION, build = buildKey, count = 0, items = {} }
        _G["ForeverGearScannerItemDB"] = db
    end
    if type(db.items) ~= "table" then
        db.items = {}
        db.count = 0
    end
    memoryItemDB = db
    return db
end

local function PruneItemDB()
    local db = GetItemDB()
    if (db.count or 0) <= ITEM_DB_MAX_ENTRIES then
        return
    end
    local entries = {}
    for k, rec in pairs(db.items) do
        if type(rec) == "table" then
            table.insert(entries, { k = k, rec = rec, t = rec.t or 0 })
        end
    end
    if #entries <= ITEM_DB_MAX_ENTRIES then
        db.count = #entries
        return
    end
    table.sort(entries, function(a, b) return a.t > b.t end)
    local kept = {}
    for i = 1, ITEM_DB_MAX_ENTRIES do
        kept[entries[i].k] = entries[i].rec
    end
    db.items = kept
    db.count = ITEM_DB_MAX_ENTRIES
end

function AGS:ClearItemDB()
    local db = GetItemDB()
    db.count = 0
    db.items = {}
    sessionUnusableCache = {}
    sessionSubTypeUnusable = {}
    ClearAllPawnCaches()
end

function AGS:GetItemDBInfo()
    local db = memoryItemDB or GetItemDB()
    return db.count or 0
end

local function CopyUnusable(src)
    if not src then
        return { level = false, subType = false, other = nil, reasons = {}, any = false }
    end
    local reasons = {}
    if src.reasons then
        for i = 1, #src.reasons do reasons[i] = src.reasons[i] end
    end
    return {
        level = src.level and true or false,
        subType = src.subType and true or false,
        other = src.other,
        reasons = reasons,
        any = src.any and true or false,
    }
end

local function HasStaticCharacterRestriction(parsed)
    if not parsed then return false end
    if parsed.unusable and parsed.unusable.other ~= nil then return true end
    local classPrefix = _G["ITEM_CLASSES_ALLOWED"]
    local classNeedle = type(classPrefix) == "string" and string.match(classPrefix, "^([^%%]+)") or "Classes:"
    local classNeedleLower = string.lower(CleanString(classNeedle))
    local skillPrefix = _G["ITEM_REQ_SKILL"]
    local skillNeedle = type(skillPrefix) == "string" and string.match(skillPrefix, "^([^%%]+)") or "Requires "
    local skillNeedleLower = string.lower(CleanString(skillNeedle))
    local minLvlPrefix = _G["ITEM_MIN_LEVEL"]
    local minLvlNeedle = type(minLvlPrefix) == "string" and string.match(minLvlPrefix, "^([^%%]+)") or "Requires Level"
    local minLvlNeedleLower = string.lower(CleanString(minLvlNeedle))
    for _, ln in ipairs(parsed.allLines or {}) do
        local low = string.lower(CleanString(ln))
        if classNeedleLower ~= "" and string.sub(low, 1, string.len(classNeedleLower)) == classNeedleLower then
            return true
        end
        if skillNeedleLower ~= "" and string.find(low, skillNeedleLower, 1, true)
            and (minLvlNeedleLower == "" or not string.find(low, minLvlNeedleLower, 1, true)) then
            return true
        end
    end
    return false
end

local function CacheSessionUnusable(variantKey, unusable, classID, subClassID)
    if not variantKey or not unusable then return end
    local ck = GetCharKey()
    local bucket = sessionUnusableCache[ck]
    if not bucket then
        bucket = {}
        sessionUnusableCache[ck] = bucket
    end
    -- Store character-level non-level restrictions (subtype/class/other); level is always recomputed live.
    local copy = CopyUnusable(unusable)
    copy.level = false
    copy.any = (copy.subType or (copy.other ~= nil)) and true or false
    bucket[variantKey] = copy

    if classID ~= nil and subClassID ~= nil then
        local subBucket = sessionSubTypeUnusable[ck]
        if not subBucket then
            subBucket = {}
            sessionSubTypeUnusable[ck] = subBucket
        end
        subBucket[tostring(classID) .. ":" .. tostring(subClassID)] = copy.subType
    end
end

local function SaveToItemDB(itemLink, parsed, displayName, classID, subClassID)
    if not itemLink or not parsed then return false end
    if parsed.isRetrieving or parsed.hasRandomEnchant or not parsed.allLines or #parsed.allLines == 0 then
        return false
    end
    local vkey = ExtractVariantKey(itemLink)
    if not vkey then return false end

    local db = memoryItemDB or GetItemDB()
    local isNew = (db.items[vkey] == nil)
    local rec = { t = GetNowEpoch() }

    local nameToStore = (displayName and displayName ~= "" and displayName)
        or (parsed.allLines[1] and parsed.allLines[1] ~= "" and parsed.allLines[1])
        or nil
    if nameToStore then rec.n = nameToStore end
    if (parsed.armor or 0) > 0 then rec.a = parsed.armor end
    if (parsed.block or 0) > 0 then rec.b = parsed.block end
    if (parsed.dps or 0) > 0 then rec.d = parsed.dps end
    if (parsed.dmgMin or 0) > 0 then rec.dn = parsed.dmgMin end
    if (parsed.dmgMax or 0) > 0 then rec.dx = parsed.dmgMax end
    if (parsed.speed or 0) > 0 then rec.sp = parsed.speed end
    if (parsed.ilvl or 0) > 0 then rec.il = parsed.ilvl end
    if (parsed.reqLevel or 0) > 0 then rec.rl = parsed.reqLevel end
    if HasStaticCharacterRestriction(parsed) then rec.cr = true end

    if parsed.stats and next(parsed.stats) ~= nil then
        local st = {}
        for k, v in pairs(parsed.stats) do st[k] = v end
        rec.s = st
    end
    if parsed.effects and #parsed.effects > 0 then
        local ef = {}
        for i = 1, #parsed.effects do ef[i] = parsed.effects[i] end
        rec.e = ef
    end

    db.items[vkey] = rec
    if isNew then
        db.count = (db.count or 0) + 1
        if db.count > ITEM_DB_MAX_ENTRIES + 1000 then
            PruneItemDB()
        end
    end
    if parsed.unusable then
        CacheSessionUnusable(vkey, parsed.unusable, classID, subClassID)
    end
    return true
end

local function LookupItemDB(itemLink, fallbackIlvl, classID, subClassID, allowUncheckedUsability)
    local vkey = ExtractVariantKey(itemLink)
    if not vkey then return nil end
    local db = memoryItemDB or GetItemDB()
    local rec = db.items[vkey]
    if type(rec) ~= "table" then return nil end

    local ck = GetCharKey()
    local cachedU = sessionUnusableCache[ck] and sessionUnusableCache[ck][vkey]
    local learnedSubUnusable = nil
    if not cachedU and not allowUncheckedUsability then
        -- Items with class/profession/reputation restrictions parse once per character session for accurate red text
        if rec.cr then return nil end
        if classID ~= nil and subClassID ~= nil then
            local subKey = tostring(classID) .. ":" .. tostring(subClassID)
            learnedSubUnusable = sessionSubTypeUnusable[ck] and sessionSubTypeUnusable[ck][subKey]
            if learnedSubUnusable == nil then
                -- Learn this character's proficiency for (classID, subClassID) from 1 tooltip parse per session
                return nil
            end
        end
    end

    local now = GetNowEpoch()
    if not rec.t or (now - rec.t) > 60 then
        rec.t = now
    end

    local parsed = NewParsedRecord(rec.il or fallbackIlvl or 0)
    parsed.itemLink = itemLink
    parsed.armor = rec.a or 0
    parsed.block = rec.b or 0
    parsed.dps = rec.d or 0
    parsed.dmgMin = rec.dn or 0
    parsed.dmgMax = rec.dx or 0
    parsed.speed = rec.sp or 0
    parsed.reqLevel = rec.rl or 0
    if rec.s then
        for k, v in pairs(rec.s) do parsed.stats[k] = v end
    end
    if rec.n and rec.n ~= "" then
        table.insert(parsed.allLines, rec.n)
    end
    if rec.e then
        for i = 1, #rec.e do
            local ef = rec.e[i]
            table.insert(parsed.effects, ef)
            table.insert(parsed.allLines, ef)
        end
    end
    if #parsed.allLines == 0 then
        table.insert(parsed.allLines, rec.n or "")
    end

    if cachedU then
        parsed.unusable = CopyUnusable(cachedU)
    elseif learnedSubUnusable == true then
        parsed.unusable.subType = true
        parsed.unusable.any = true
    end

    return parsed, rec.n
end

local function GetOrParseHyperlink(itemLink, baseIlvl, classID, subClassID)
    if not itemLink or itemLink == "" then
        return NewParsedRecord(baseIlvl or 0), false
    end
    local cachedParsed = LookupItemDB(itemLink, baseIlvl, classID, subClassID)
    if cachedParsed then
        return cachedParsed, true
    end
    local parsed = ParseHyperlinkTooltip(itemLink, baseIlvl)
    if parsed and not parsed.isRetrieving and not parsed.hasRandomEnchant and #parsed.allLines > 0 then
        SaveToItemDB(itemLink, parsed, parsed.allLines[1], classID, subClassID)
    end
    return parsed, false
end

local function IsEquipmentItem(itemID)
    if not itemID or not C_Item or not C_Item.GetItemInfoInstant then return false end
    local _, _, _, itemEquipLoc, _, classID = C_Item.GetItemInfoInstant(itemID)
    if not itemEquipLoc or itemEquipLoc == "" or itemEquipLoc == "INVTYPE_NON_EQUIP" or itemEquipLoc == "INVTYPE_BAG" then
        return false
    end
    local weaponClass = Enum and Enum.ItemClass and Enum.ItemClass.Weapon or 2
    local armorClass = Enum and Enum.ItemClass and Enum.ItemClass.Armor or 4
    return classID == weaponClass or classID == armorClass
end

local function GetRealmCache()
    local db = _G.ForeverGearScannerCache
    if type(db) ~= "table" or db.version ~= CACHE_VERSION then
        db = { version = CACHE_VERSION, realms = {} }
        _G.ForeverGearScannerCache = db
    end
    if type(db.realms) ~= "table" then
        db.realms = {}
    end
    local realmKey = (GetRealmName and GetRealmName()) or "Default"
    local rc = db.realms[realmKey]
    if type(rc) ~= "table" then
        rc = { scanTime = 0, variantCount = 0, items = {} }
        db.realms[realmKey] = rc
    end
    if type(rc.items) ~= "table" then rc.items = {} end
    memoryRealmCache = rc
    return rc
end

local function PruneLinkCache()
    local rc = GetRealmCache()
    local now = GetNowEpoch()
    local validEntries = {}
    for itemID, bucket in pairs(rc.items) do
        if type(bucket) == "table" then
            for link, entry in pairs(bucket) do
                if type(entry) == "table" and entry.link and entry.updatedAt and (now - entry.updatedAt) <= CACHE_TTL_SECONDS then
                    table.insert(validEntries, { itemID = itemID, link = link, entry = entry })
                end
            end
        end
    end
    if #validEntries > CACHE_MAX_ITEMS then
        table.sort(validEntries, function(a, b)
            return (a.entry.updatedAt or 0) > (b.entry.updatedAt or 0)
        end)
    end
    local keptTotal = 0
    local keptItems = {}
    local limit = math.min(#validEntries, CACHE_MAX_ITEMS)
    for i = 1, limit do
        local rec = validEntries[i]
        local bucket = keptItems[rec.itemID]
        if not bucket then
            bucket = {}
            keptItems[rec.itemID] = bucket
        end
        bucket[rec.link] = rec.entry
        keptTotal = keptTotal + 1
    end
    rc.items = keptItems
    rc.variantCount = keptTotal
    if rc.scanTime and rc.scanTime > 0 and (now - rc.scanTime) > CACHE_TTL_SECONDS then
        rc.scanTime = 0
    end
end

function AGS:ClearLinkCache()
    local rc = GetRealmCache()
    rc.scanTime = 0
    rc.variantCount = 0
    rc.items = {}
end

function AGS:GetSnapshotInfo()
    local rc = memoryRealmCache or GetRealmCache()
    local now = GetNowEpoch()
    local scanTime = rc.scanTime or 0
    if scanTime > 0 and (now - scanTime) > CACHE_TTL_SECONDS then
        return 0, 0
    end
    local count = 0
    for _, bucket in pairs(rc.items) do
        if type(bucket) == "table" then
            for _, entry in pairs(bucket) do
                if type(entry) == "table" and entry.updatedAt and (now - entry.updatedAt) <= CACHE_TTL_SECONDS then
                    count = count + 1
                end
            end
        end
    end
    rc.variantCount = count
    return count, scanTime
end

local function ExtractLinkDisplayName(itemLink)
    if not itemLink then return nil end
    return string.match(itemLink, "|h%[(.-)%]|h")
end

local function ResolveTrueItemLevel(itemLink, fallbackIlvl)
    if fallbackIlvl and fallbackIlvl > 0 then return fallbackIlvl end
    if itemLink and C_Item and C_Item.GetItemInfo then
        local _, _, _, realIlvl = C_Item.GetItemInfo(itemLink)
        if realIlvl and realIlvl > 0 then return realIlvl end
    end
    return 0
end

local function RecordCachedLink(itemID, itemLink, ilvl, price, nameHint, targetItems, replacePrice)
    if not itemID or not itemLink or itemLink == "" or not string.find(itemLink, "|H", 1, true) then
        return false
    end
    if not IsEquipmentItem(itemID) then return false end

    local rc = memoryRealmCache or GetRealmCache()
    local itemsMap = targetItems or rc.items
    local bucket = itemsMap[itemID]
    if not bucket then
        bucket = {}
        itemsMap[itemID] = bucket
    end

    local vkey = ExtractVariantKey(itemLink)
    local removedOld = false
    if replacePrice and bucket[itemLink] == nil and vkey then
        for oldLink in pairs(bucket) do
            if ExtractVariantKey(oldLink) == vkey then
                bucket[oldLink] = nil
                removedOld = true
            end
        end
    end

    local isNew = (bucket[itemLink] == nil) and (not removedOld)
    local resolvedIlvl = ResolveTrueItemLevel(itemLink, ilvl)
    local displayName = ExtractLinkDisplayName(itemLink) or nameHint or ""
    local existing = bucket[itemLink]
    local existingPrice = existing and existing.price or 0
    local bestPrice = existingPrice
    if price and price > 0 then
        if replacePrice or existingPrice <= 0 then
            bestPrice = price
        else
            bestPrice = math.min(existingPrice, price)
        end
    end

    bucket[itemLink] = {
        link = itemLink,
        name = displayName,
        ilvl = resolvedIlvl,
        price = bestPrice,
        updatedAt = GetNowEpoch(),
    }
    if not targetItems and isNew then
        rc.variantCount = (rc.variantCount or 0) + 1
        if not AGS.IsFullScanning and not scanState.auctionatorIngestQueue and rc.variantCount > CACHE_MAX_ITEMS + 500 then
            PruneLinkCache()
        end
    end
    return true
end

local function LookupCachedVariants(itemID, itemLevel, browseName)
    local rc = memoryRealmCache or GetRealmCache()
    local bucket = itemID and rc.items[itemID]
    if not bucket then return nil end

    local now = GetNowEpoch()
    local baseItemName = (C_Item and C_Item.GetItemInfo and select(1, C_Item.GetItemInfo(itemID))) or ""
    local lowerBrowse = browseName and string.lower(browseName) or ""
    local lowerBase = string.lower(baseItemName)
    local browseLacksSuffix = (lowerBrowse == "" or lowerBrowse == lowerBase)

    local exactMatches = {}
    local fallbackMatches = {}
    for _, entry in pairs(bucket) do
        if type(entry) == "table" and entry.link and entry.updatedAt and (now - entry.updatedAt) <= CACHE_TTL_SECONDS then
            local lowerEntry = string.lower(entry.name or "")
            if lowerBrowse ~= "" and lowerEntry == lowerBrowse then
                table.insert(exactMatches, entry)
            elseif browseLacksSuffix then
                local ilvlOK = (itemLevel or 0) == 0 or (entry.ilvl or 0) == 0 or entry.ilvl == itemLevel
                if ilvlOK then
                    table.insert(fallbackMatches, entry)
                end
            end
        end
    end

    local chosen = (#exactMatches > 0) and exactMatches or fallbackMatches
    if #chosen == 0 then return nil end
    if #chosen > 1 then
        table.sort(chosen, function(a, b)
            local pA = (a.price and a.price > 0) and a.price or 99999999999
            local pB = (b.price and b.price > 0) and b.price or 99999999999
            return pA < pB
        end)
        if #chosen > MAX_CACHED_VARIANTS_PER_ITEM then
            local trimmed = {}
            for i = 1, MAX_CACHED_VARIANTS_PER_ITEM do
                trimmed[i] = chosen[i]
            end
            chosen = trimmed
        end
    end
    return chosen
end

---------------------------------------------------------------------------
-- Localized Random-Enchant Suffix Pre-Filter (Auctionator Forever Pattern)
---------------------------------------------------------------------------
local BONUS_ID_STATS = {
    [12688] = { intellect = true },
    [12689] = { spirit = true },
    [12690] = { stamina = true },
    [12691] = { intellect = true, spirit = true }, -- of the Owl
    [12720] = { intellect = true, spirit = true }, -- of the Owl (Forever)
    [12718] = { intellect = true, stamina = true }, -- of the Eagle
    [12719] = { stamina = true, spirit = true }, -- of the Whale
    [12721] = { agility = true, stamina = true }, -- of the Monkey
    [12722] = { strength = true, stamina = true }, -- of the Bear
    [12723] = { strength = true, intellect = true }, -- of the Gorilla
    [12724] = { agility = true, intellect = true }, -- of the Falcon
    [12725] = { strength = true, spirit = true }, -- of the Boar
    [12726] = { agility = true, spirit = true }, -- of the Wolf
    [12727] = { strength = true, agility = true }, -- of the Tiger
    [12728] = { agility = true },
    [12729] = { intellect = true },
    [12730] = { spirit = true },
    [12731] = { stamina = true },
    [12732] = { strength = true },
    [12733] = { ["attack power"] = true },
    [12735] = { healing = true, ["spell power"] = true },
    [12736] = { defense = true },
    [12756] = { ["arcane spell damage"] = true, ["spell power"] = true },
    [12757] = { ["fire spell damage"] = true, ["spell power"] = true },
    [12758] = { ["frost spell damage"] = true, ["spell power"] = true },
    [12759] = { ["holy spell damage"] = true, ["spell power"] = true },
    [12760] = { ["nature spell damage"] = true, ["spell power"] = true },
    [12761] = { ["shadow spell damage"] = true, ["spell power"] = true },
    [12963] = { ["arcane resistance"] = true },
    [12986] = { ["frost resistance"] = true },
    [12987] = { ["nature resistance"] = true },
    [12988] = { ["shadow resistance"] = true },
    [12989] = { ["fire resistance"] = true },
}

-- English Classic/Forever suffix fallbacks (merged safely without overwriting client-probed localized names)
local EN_SUFFIX_STATS = {
    ["of intellect"]       = { intellect = true },
    ["of spirit"]          = { spirit = true },
    ["of stamina"]         = { stamina = true },
    ["of strength"]        = { strength = true },
    ["of agility"]         = { agility = true },
    ["of the owl"]         = { intellect = true, spirit = true },
    ["of the eagle"]       = { intellect = true, stamina = true },
    ["of the whale"]       = { stamina = true, spirit = true },
    ["of the monkey"]      = { agility = true, stamina = true },
    ["of the bear"]        = { strength = true, stamina = true },
    ["of the gorilla"]     = { strength = true, intellect = true },
    ["of the falcon"]      = { agility = true, intellect = true },
    ["of the boar"]        = { strength = true, spirit = true },
    ["of the wolf"]        = { agility = true, spirit = true },
    ["of the tiger"]       = { strength = true, agility = true },
    ["of power"]           = { ["attack power"] = true },
    ["of striking"]        = { ["attack power"] = true },
    ["of marksmanship"]    = { ["attack power"] = true, ["ranged attack power"] = true },
    ["of healing"]         = { healing = true, ["spell power"] = true },
    ["of restoration"]     = { healing = true, ["spell power"] = true, mp5 = true },
    ["of spell power"]     = { ["spell power"] = true },
    ["of concentration"]   = { mp5 = true },
    ["of regeneration"]    = { hp5 = true },
    ["of defense"]         = { defense = true },
    ["of blocking"]        = { block = true, ["block value"] = true },
    ["of eluding"]         = { dodge = true },
    ["of arcane wrath"]    = { ["arcane spell damage"] = true, ["spell power"] = true },
    ["of fiery wrath"]     = { ["fire spell damage"] = true, ["spell power"] = true },
    ["of frozen wrath"]    = { ["frost spell damage"] = true, ["spell power"] = true },
    ["of holy wrath"]      = { ["holy spell damage"] = true, ["spell power"] = true },
    ["of nature's wrath"]  = { ["nature spell damage"] = true, ["spell power"] = true },
    ["of shadow wrath"]    = { ["shadow spell damage"] = true, ["spell power"] = true },
    ["of arcane resistance"] = { ["arcane resistance"] = true },
    ["of fire resistance"]   = { ["fire resistance"] = true },
    ["of frost resistance"]  = { ["frost resistance"] = true },
    ["of nature resistance"] = { ["nature resistance"] = true },
    ["of shadow resistance"] = { ["shadow resistance"] = true },
}

local suffixPoolByName = {}
local suffixTableReady = false
local PROBE_ITEM_ID = 10259
local PROBE_LINK_TMPL = "item:10259::::::::14:1485::1:1:%d:1:28:5239:::::"

local function BuildSuffixLookupTable()
    if suffixTableReady then return true end
    local populated = false
    if C_Item then
        local getName = C_Item.GetItemNameByID or C_Item.GetItemInfo
        if getName then
            local baseName = getName(PROBE_ITEM_ID)
            if baseName and baseName ~= "" then
                local prefix = baseName .. " "
                local prefixLen = string.len(prefix)
                for bonusID, statPool in pairs(BONUS_ID_STATS) do
                    local bonusName = getName(string.format(PROBE_LINK_TMPL, bonusID))
                    if bonusName and bonusName ~= "" and bonusName ~= baseName then
                        local suffix = nil
                        if string.sub(bonusName, 1, prefixLen) == prefix then
                            suffix = string.sub(bonusName, prefixLen + 1)
                        end
                        if suffix and suffix ~= "" then
                            suffixPoolByName[string.lower(suffix)] = statPool
                            populated = true
                        end
                    end
                end
            elseif C_Item.RequestLoadItemDataByID then
                C_Item.RequestLoadItemDataByID(PROBE_ITEM_ID)
            end
        end
    end
    if AGS.Locale == "enUS" then
        for suffixLower, statPool in pairs(EN_SUFFIX_STATS) do
            if not suffixPoolByName[suffixLower] then
                suffixPoolByName[suffixLower] = statPool
                populated = true
            end
        end
    end
    if populated then
        suffixTableReady = true
    end
    return populated
end

local WEAPON_BASE_STATS = {
    ["dps"] = true,
    ["speed"] = true,
    ["min damage"] = true,
    ["max damage"] = true,
}

local function SuffixMightMatchStats(itemName, statFilters, baseParsed)
    if not itemName or itemName == "" or not statFilters or #statFilters == 0 then
        return true
    end
    if not suffixTableReady then
        BuildSuffixLookupTable()
    end
    if not suffixTableReady then return true end

    local lowerName = string.lower(itemName)
    local matchedPool = nil
    local matchedLen = 0
    for suffixLower, pool in pairs(suffixPoolByName) do
        local sLen = string.len(suffixLower)
        if sLen > matchedLen and string.len(lowerName) > sLen + 1 and string.sub(lowerName, -sLen) == suffixLower then
            matchedPool = pool
            matchedLen = sLen
        end
    end
    if not matchedPool then
        return true -- Unmapped/hybrid suffix or base name: never exclude blindly
    end

    for _, sf in ipairs(statFilters) do
        local canon = CanonicalizeStatName(sf.name)
        local isRawText = (sf.min == 0 and sf.max == 0)
        if not WEAPON_BASE_STATS[canon] and not isRawText and not (baseParsed and MatchesSingleStatFilter(baseParsed, sf)) then
            if not matchedPool[canon] then
                return false
            end
        elseif isRawText and not matchedPool[canon] and not (baseParsed and MatchesSingleStatFilter(baseParsed, sf)) then
            -- Known canonical stat in raw-text mode (min=0, max=0) still gets suffix pre-filtered
            if STAT_CANONICAL_NAMES[string.lower(CleanString(sf.name or ""))] or (AGS.LocalizedStatAliases and AGS.LocalizedStatAliases[string.lower(CleanString(sf.name or ""))]) then
                if not WEAPON_BASE_STATS[canon] then
                    return false
                end
            end
        end
    end
    return true
end
AGS.SuffixMightMatchStats = SuffixMightMatchStats

local function NeedsStatsInspect(item)
    if not item or not item.itemKey or item.resolvedItemLink then return false end
    local p = item.parsed
    if p and p.hasRandomEnchant then return true end
    local missingStats = not p or (next(p.stats) == nil and #p.effects == 0)
    if missingStats and ((item.itemKey.itemSuffix and item.itemKey.itemSuffix ~= 0) or (item.quality or 0) >= 2) then
        return true
    end
    return false
end
AGS.NeedsStatsInspect = NeedsStatsInspect

local function ListContains(list, target)
    for _, v in ipairs(list) do
        if v == target then return true end
    end
    return false
end

local function QueuePendingHyperlink(item, itemLink)
    if not item or not itemLink or itemLink == "" then return end
    item.pendingHyperlink = itemLink
    item._hyperlinkRetries = (item._hyperlinkRetries or 0) + 1
    if C_Item and C_Item.RequestLoadItemDataByID and item.itemID then
        C_Item.RequestLoadItemDataByID(item.itemID)
    end
    if not ListContains(scanState.pendingHyperlinkItems, item) then
        table.insert(scanState.pendingHyperlinkItems, item)
    end
end

local function RepairHyperlinkName(itemLink, fallbackName)
    if not itemLink or itemLink == "" then return itemLink end
    local label = ExtractLinkDisplayName(itemLink)
    if label and label ~= "" then
        return itemLink
    end
    local chosen = (fallbackName and fallbackName ~= "") and fallbackName or nil
    if not chosen and C_Item and C_Item.GetItemInfo then
        local infoName, fullLink = C_Item.GetItemInfo(itemLink)
        local fullLabel = fullLink and ExtractLinkDisplayName(fullLink) or nil
        if fullLabel and fullLabel ~= "" then
            chosen = fullLabel
        elseif infoName and infoName ~= "" then
            chosen = infoName
        end
    end
    if chosen and chosen ~= "" then
        local safeName = string.gsub(chosen, "%%", "%%%%")
        return (string.gsub(itemLink, "|h%[.-%]|h", "|h[" .. safeName .. "]|h", 1))
    end
    return itemLink
end

local function ApplyPawnUpgrade(item, linkOrKey)
    if not item or item.pawnUpgrades then return end
    local pawnPct, pawnScale, pawnExisting, pawnUpgrades = EvaluatePawnUpgrade(linkOrKey, item.itemID)
    if pawnUpgrades then
        item.pawnUpgrade = pawnPct
        item.pawnScale = pawnScale
        item.pawnExisting = pawnExisting
        item.pawnUpgrades = pawnUpgrades
    end
end

local function ApplyResolvedItemLink(item, itemLink, skipCacheRecord, skipPawn)
    if not item or not itemLink or itemLink == "" then return false end

    local newParsed = GetOrParseHyperlink(itemLink, item.ilvl, item.classID, item.subClassID)
    if not newParsed or #newParsed.allLines == 0 or newParsed.isRetrieving then
        QueuePendingHyperlink(item, itemLink)
        return false
    end

    local titleFromTip = newParsed.allLines[1]
    local fallbackName = (titleFromTip and titleFromTip ~= "" and titleFromTip) or item.name
    itemLink = RepairHyperlinkName(itemLink, fallbackName)

    item.pendingHyperlink = nil
    item._hyperlinkRetries = nil
    item.resolvedItemLink = itemLink
    item.link = itemLink

    local linkName = ExtractLinkDisplayName(itemLink)
    if linkName and linkName ~= "" then
        item.name = linkName
    elseif fallbackName and fallbackName ~= "" then
        item.name = fallbackName
    end

    item.parsed = newParsed
    if newParsed.ilvl and newParsed.ilvl > 0 then
        item.ilvl = newParsed.ilvl
    end
    if newParsed.reqLevel and newParsed.reqLevel > 0 then
        item.reqLevel = newParsed.reqLevel
    end
    item.unusable = BuildUnusableState(newParsed, item.itemSubType, item.reqLevel or 0)

    if not skipPawn then
        item.pawnUpgrades = nil
        ApplyPawnUpgrade(item, itemLink)
    end

    if not skipCacheRecord then
        RecordCachedLink(item.itemID, itemLink, item.ilvl, item.buyoutPrice, item.name)
    end
    return true
end

local function RemoveItemFromResults(target)
    for i = #AGS.RawResults, 1, -1 do
        if AGS.RawResults[i] == target then
            table.remove(AGS.RawResults, i)
        end
    end
end

local function OnItemResolved(item)
    local priceChanged = item._priceUpdated
    item._priceUpdated = nil
    local overBudget = (AGS.Filters.maxBuyout or 0) > 0 and (item.buyoutPrice or 0) > AGS.Filters.maxBuyout
    if item._deferredCandidate then
        item._deferredCandidate = nil
        if PassesFilter(item, true) then
            if not ListContains(AGS.RawResults, item) then
                table.insert(AGS.RawResults, item)
            end
            if (not AGS.Filters.upgradesOnly or (item.pawnUpgrade or 0) > 0) and not ListContains(AGS.Results, item) then
                table.insert(AGS.Results, item)
            end
            AGS:SortResults()
        end
    elseif overBudget then
        RemoveItemFromResults(item)
        AGS:RebuildResults()
    elseif AGS.Filters.upgradesOnly then
        AGS:RebuildResults()
    elseif AGS.SortKey ~= "buyout" or priceChanged then
        AGS:SortResults()
    elseif AGS.UI and AGS.UI.UpdateResults then
        AGS.UI:UpdateResults()
    end

    if AGS.UI and AGS.UI.RefreshTooltipForItem then
        AGS.UI:RefreshTooltipForItem(item)
    end
end

local function CanUsePawnFastPath()
    local fl = AGS.Filters
    return fl.upgradesOnly and AGS:HasPawn()
        and #fl.stats == 0
        and (fl.minArmor or 0) == 0 and (fl.maxArmor or 0) == 0
        and (fl.minDamage or 0) == 0 and (fl.maxDamage or 0) == 0
        and (fl.minDPS or 0) == 0 and (fl.maxDPS or 0) == 0
        and (fl.minSpeed or 0) == 0 and (fl.maxSpeed or 0) == 0
end

local function BuildBrowseItem(browseResult)
    local itemKey = browseResult.itemKey
    if not itemKey or not itemKey.itemID then return nil end
    local minPrice = browseResult.minPrice or 0
    if minPrice <= 0 then return nil end
    local fl = AGS.Filters
    if fl.maxBuyout > 0 and minPrice > fl.maxBuyout then return nil end

    local _, itemType, itemSubType, itemEquipLoc, icon, classID, subClassID = C_Item.GetItemInfoInstant(itemKey.itemID)
    if not itemEquipLoc or itemEquipLoc == "" then return nil end

    local keyInfo = C_AuctionHouse.GetItemKeyInfo(itemKey)
    local itemName, itemLink, itemQuality, itemLevel, itemMinLevel = C_Item.GetItemInfo(itemKey.itemID)
    local isCached = not C_Item.IsItemDataCachedByID or C_Item.IsItemDataCachedByID(itemKey.itemID)
    if not isCached then
        if C_Item.RequestLoadItemDataByID then
            C_Item.RequestLoadItemDataByID(itemKey.itemID)
        end
        return false
    end

    local quality = (keyInfo and keyInfo.quality) or itemQuality or 1
    if fl.qualityIndex and fl.qualityIndex > 0 and quality < (fl.qualityIndex - 1) then
        return nil
    end

    local name = (keyInfo and keyInfo.itemName) or itemName
    local getSampleLink = C_AuctionHouse and C_AuctionHouse["GetItemKeySampleLink"]
    local sampleLink = getSampleLink and getSampleLink(itemKey) or nil
    local ilvl0 = (itemKey.itemLevel and itemKey.itemLevel > 0 and itemKey.itemLevel) or itemLevel or 0

    -- When live AH reports totalQuantity == 1 with a live sampleLink, trust that exact live listing
    -- instead of older multi-variant Full Scan cache entries (prevents showing sold-out variants).
    local singleLiveSample = ((browseResult.totalQuantity or 0) == 1) and sampleLink and sampleLink ~= ""
    local cachedVars = (not singleLiveSample) and LookupCachedVariants(itemKey.itemID, ilvl0, name) or nil

    if CanUsePawnFastPath() then
        if cachedVars and #cachedVars > 0 then
            local anyUp = false
            for _, v in ipairs(cachedVars) do
                if select(4, EvaluatePawnUpgrade(v.link, itemKey.itemID)) then
                    anyUp = true
                    break
                end
            end
            if not anyUp then return nil end
        elseif sampleLink and sampleLink ~= "" then
            if not select(4, EvaluatePawnUpgrade(sampleLink, itemKey.itemID)) then
                return nil
            end
        elseif (itemKey.itemSuffix or 0) == 0 and quality < 2 and itemLink then
            if not select(4, EvaluatePawnUpgrade(itemLink, itemKey.itemID)) then
                return nil
            end
        end
    end

    -- Avoid double tooltip parse when cached link variants exist: ProcessBrowseItemWithCache resolves each variant via ItemDB
    if cachedVars and #cachedVars > 0 then
        if not name then
            if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemKey.itemID) end
            return false
        end
        local finalReq0 = itemMinLevel or 0
        return {
            itemKey = itemKey,
            itemID = itemKey.itemID,
            name = name,
            link = itemLink or name,
            sampleLink = (sampleLink and sampleLink ~= "") and sampleLink or nil,
            texture = (keyInfo and keyInfo.iconFileID) or icon,
            quality = quality,
            ilvl = ilvl0,
            reqLevel = finalReq0,
            equipSlot = itemEquipLoc,
            itemType = itemType or "",
            itemSubType = itemSubType or "",
            classID = classID,
            subClassID = subClassID,
            buyoutPrice = minPrice,
            minBid = minPrice,
            totalQuantity = browseResult.totalQuantity or 1,
            unusable = { level = false, subType = false, other = nil, reasons = {}, any = false },
            parsed = NewParsedRecord(ilvl0),
            _cachedVariants = cachedVars,
        }
    end

    -- Try ItemDB before hitting C_TooltipInfo (using sampleLink if available, or fixed itemLink when itemSuffix == 0)
    local parsed = nil
    local usedSampleLink = false
    if sampleLink and sampleLink ~= "" then
        local sampleParsed = GetOrParseHyperlink(sampleLink, ilvl0, classID, subClassID)
        if sampleParsed and not sampleParsed.isRetrieving and #sampleParsed.allLines > 0 then
            parsed = sampleParsed
            usedSampleLink = true
        end
    end
    if not parsed and (itemKey.itemSuffix or 0) == 0 and itemLink and itemLink ~= "" then
        local dbParsed = LookupItemDB(itemLink, ilvl0, classID, subClassID)
        if dbParsed then
            parsed = dbParsed
        end
    end
    if not parsed then
        parsed = ParseItemKeyTooltip(itemKey)
        if parsed and not parsed.isRetrieving and not parsed.hasRandomEnchant and #parsed.allLines > 0 then
            local saveLink = parsed.itemLink or ((itemKey.itemSuffix or 0) == 0 and itemLink) or nil
            if saveLink and saveLink ~= "" then
                SaveToItemDB(saveLink, parsed, parsed.allLines[1] or name, classID, subClassID)
            end
        end
    end

    local link = (usedSampleLink and sampleLink) or parsed.itemLink or itemLink
    if itemKey.itemSuffix and itemKey.itemSuffix ~= 0 and parsed.allLines[1] and parsed.allLines[1] ~= "" then
        if not name or #parsed.allLines[1] > #name then
            name = parsed.allLines[1]
        end
    end
    if not name or parsed.isRetrieving or #parsed.allLines == 0 then
        if C_Item.RequestLoadItemDataByID then
            C_Item.RequestLoadItemDataByID(itemKey.itemID)
        end
        return false -- signals item info not cached yet
    end

    local finalIlvl = (itemKey.itemLevel and itemKey.itemLevel > 0 and itemKey.itemLevel)
        or (parsed.ilvl > 0 and parsed.ilvl)
        or itemLevel or 0
    local finalReqLevel = (parsed.reqLevel > 0 and parsed.reqLevel) or itemMinLevel or 0

    -- Forever 16001 native API: GetItemKeySampleLink returns an auction's real rolled itemLink
    -- ("of the Owl", "of the Tiger", etc.) directly from the browse row when fetched via GetItemKeyInfo.
    if (not sampleLink or sampleLink == "") and getSampleLink then
        local needsSample = parsed.hasRandomEnchant
            or (next(parsed.stats) == nil and #parsed.effects == 0 and (quality >= 2 or (itemKey.itemSuffix or 0) ~= 0))
        if needsSample and (browseResult._sampleTries or 0) < 2 then
            browseResult._sampleTries = (browseResult._sampleTries or 0) + 1
            return false -- wait briefly for ITEM_KEY_ITEM_INFO_RECEIVED sample link
        end
    end

    local u = BuildUnusableState(parsed, itemSubType, finalReqLevel)

    local built = {
        itemKey = itemKey,
        itemID = itemKey.itemID,
        name = name,
        link = link or name,
        sampleLink = (sampleLink and sampleLink ~= "") and sampleLink or nil,
        texture = (keyInfo and keyInfo.iconFileID) or icon,
        quality = quality,
        ilvl = finalIlvl,
        reqLevel = finalReqLevel,
        equipSlot = itemEquipLoc,
        itemType = itemType or "",
        itemSubType = itemSubType or "",
        classID = classID,
        subClassID = subClassID,
        buyoutPrice = minPrice,
        minBid = minPrice,
        totalQuantity = browseResult.totalQuantity or 1,
        unusable = u,
        parsed = parsed,
    }
    if usedSampleLink then
        local repaired = RepairHyperlinkName(sampleLink, parsed.allLines[1] or name)
        built.resolvedItemLink = repaired
        built.link = repaired
        local linkName = ExtractLinkDisplayName(repaired)
        if linkName and linkName ~= "" then built.name = linkName end
    end
    return built
end

---------------------------------------------------------------------------
-- Sorting
---------------------------------------------------------------------------
function AGS:SortResults()
    table.sort(self.Results, function(a, b)
        local valA, valB
        if self.SortKey == "buyout" then
            valA = a.buyoutPrice > 0 and a.buyoutPrice or 99999999999
            valB = b.buyoutPrice > 0 and b.buyoutPrice or 99999999999
        elseif self.SortKey == "pawn" then
            valA = a.pawnUpgrade or 0
            valB = b.pawnUpgrade or 0
        elseif self.SortKey == "name" then
            valA = a.name
            valB = b.name
        else
            valA = ResolveStatValue(a.parsed, self.SortKey) or 0
            valB = ResolveStatValue(b.parsed, self.SortKey) or 0
        end

        if valA == valB then
            return a.name < b.name
        end

        if self.SortDescending then
            return valA > valB
        else
            return valA < valB
        end
    end)

    if self.UI and self.UI.UpdateResults then
        self.UI:UpdateResults()
    end
end

function AGS:SetSort(key)
    if self.SortKey == key then
        self.SortDescending = not self.SortDescending
    else
        self.SortKey = key
        self.SortDescending = (key ~= "buyout")
    end
    self:SortResults()
end

---------------------------------------------------------------------------
-- Build C_AuctionHouse BrowseQuery
---------------------------------------------------------------------------
local function BuildClassFilters()
    local fl = AGS.Filters
    local invEnum = fl.invTypeFilter ~= "" and INVTYPE_TO_ENUM[fl.invTypeFilter] or nil
    local filters = {}

    if fl.invTypeFilter == "SLOT_WAND" then
        local wandSub = (Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Wand) or 19
        table.insert(filters, {
            classID = Enum.ItemClass.Weapon,
            subClassID = wandSub,
            inventoryType = Enum.InventoryType and Enum.InventoryType.IndexRangedrightType or nil,
        })
        return filters
    end

    if invEnum then
        -- Match Blizzard/TSM special slot rules
        if invEnum == Enum.InventoryType.IndexChestType or invEnum == Enum.InventoryType.IndexRobeType then
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexChestType })
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexRobeType })
            return filters
        elseif invEnum == Enum.InventoryType.IndexNeckType
            or invEnum == Enum.InventoryType.IndexFingerType
            or invEnum == Enum.InventoryType.IndexTrinketType
            or invEnum == Enum.InventoryType.IndexHoldableType
            or invEnum == Enum.InventoryType.IndexBodyType
            or (Enum.InventoryType.IndexTabardType and invEnum == Enum.InventoryType.IndexTabardType) then
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = fl.subClassID or Enum.ItemArmorSubclass.Generic, inventoryType = invEnum })
            return filters
        elseif invEnum == Enum.InventoryType.IndexCloakType then
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = fl.subClassID or Enum.ItemArmorSubclass.Cloth, inventoryType = invEnum })
            return filters
        elseif Enum.InventoryType.IndexShieldType and invEnum == Enum.InventoryType.IndexShieldType then
            local shieldSub = (Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Shield) or fl.subClassID
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = shieldSub, inventoryType = invEnum })
            return filters
        elseif Enum.InventoryType.IndexRelicType and invEnum == Enum.InventoryType.IndexRelicType then
            table.insert(filters, { classID = Enum.ItemClass.Armor, subClassID = fl.subClassID, inventoryType = invEnum })
            return filters
        elseif Enum.InventoryType.IndexRangedType and (invEnum == Enum.InventoryType.IndexRangedType or invEnum == Enum.InventoryType.IndexRangedrightType) then
            local weaponClass = fl.classID or Enum.ItemClass.Weapon
            table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexRangedType })
            if Enum.InventoryType.IndexRangedrightType then
                table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexRangedrightType })
            end
            return filters
        elseif Enum.InventoryType.IndexWeaponType and invEnum == Enum.InventoryType.IndexWeaponType then
            local weaponClass = fl.classID or Enum.ItemClass.Weapon
            table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponType })
            if Enum.InventoryType.IndexWeaponmainhandType then
                table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponmainhandType })
            end
            if Enum.InventoryType.IndexWeaponoffhandType then
                table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponoffhandType })
            end
            return filters
        elseif Enum.InventoryType.IndexWeaponmainhandType and invEnum == Enum.InventoryType.IndexWeaponmainhandType then
            local weaponClass = fl.classID or Enum.ItemClass.Weapon
            table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponmainhandType })
            if Enum.InventoryType.IndexWeaponType then
                table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponType })
            end
            return filters
        elseif Enum.InventoryType.IndexWeaponoffhandType and invEnum == Enum.InventoryType.IndexWeaponoffhandType then
            local weaponClass = fl.classID or Enum.ItemClass.Weapon
            table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponoffhandType })
            if Enum.InventoryType.IndexWeaponType then
                table.insert(filters, { classID = weaponClass, subClassID = fl.subClassID, inventoryType = Enum.InventoryType.IndexWeaponType })
            end
            return filters
        end
    end

    if fl.classID then
        table.insert(filters, {
            classID = fl.classID,
            subClassID = fl.subClassID,
            inventoryType = invEnum,
        })
    elseif invEnum then
        local isWeaponSlot = (Enum.InventoryType.Index2HweaponType and invEnum == Enum.InventoryType.Index2HweaponType)
            or (Enum.InventoryType.IndexThrownType and invEnum == Enum.InventoryType.IndexThrownType)
        local itemClass = isWeaponSlot and Enum.ItemClass.Weapon or Enum.ItemClass.Armor
        -- Two-Hand and Thrown belong to Weapon; Head/Shoulder/Waist/Legs/Feet/Wrist/Hands belong to Armor
        table.insert(filters, { classID = itemClass, subClassID = fl.subClassID, inventoryType = invEnum })
    else
        -- Default: Both Weapons and Armor
        table.insert(filters, { classID = Enum.ItemClass.Weapon, inventoryType = invEnum })
        table.insert(filters, { classID = Enum.ItemClass.Armor, inventoryType = invEnum })
    end

    return filters
end

local function IsAHReady()
    return not C_AuctionHouse.IsThrottledMessageSystemReady or C_AuctionHouse.IsThrottledMessageSystemReady()
end

local function DispatchBrowseOrWait(query)
    scanState.lastRequestTime = GetTime()
    if IsAHReady() then
        scanState.pendingQuery = nil
        scanState.pendingMore = false
        scanState.phase = SCAN_STATE_BROWSING
        if query then
            scanState.moreInFlight = false
            C_AuctionHouse.SendBrowseQuery(query)
        else
            scanState.moreInFlight = true
            C_AuctionHouse.RequestMoreBrowseResults()
        end
    else
        scanState.phase = SCAN_STATE_THROTTLED
        if query then
            scanState.pendingQuery = query
            scanState.pendingMore = false
        else
            scanState.pendingMore = true
            scanState.pendingQuery = nil
        end
        if AGS.UI then AGS.UI:SetStatus(L.STATUS_THROTTLE_WAIT or "Waiting for AH throttle...") end
    end
end

local function TryPipelineMoreBrowseResults()
    if not AGS.IsScanning or scanState.moreInFlight or scanState.pendingMore then return end
    if not C_AuctionHouse or not C_AuctionHouse.HasFullBrowseResults or C_AuctionHouse.HasFullBrowseResults() then return end
    if IsAHReady() then
        scanState.moreInFlight = true
        scanState.lastRequestTime = GetTime()
        C_AuctionHouse.RequestMoreBrowseResults()
    else
        scanState.pendingMore = true
    end
end

local function ResetResolveState()
    scanState.pendingResolveItem = nil
    scanState.resolveCandidates = {}
    scanState.resolveQueue = {}
    scanState.resolveWaitUntil = 0
    scanState.resolveSentTime = 0
    scanState.resolveCount = 0
    scanState.refreshQueue = {}
    scanState.pendingRefresh = nil
    scanState.refreshTotal = 0
    scanState.refreshDone = 0
    scanState.pendingHyperlinkItems = {}
end

local function ResetScanState()
    AGS.IsScanning = false
    AGS.IsFullScanning = false
    scanState.phase = SCAN_STATE_IDLE
    scanState.forceRefreshPrices = false
    scanState.pendingResults = {}
    scanState.retryQueue = {}
    scanState.retryWaitUntil = 0
    scanState.batchIndex = 0
    scanState.pendingQuery = nil
    scanState.pendingMore = false
    scanState.hasReceivedFirstPage = false
    scanState.moreInFlight = false
    scanState.pendingBuyItem = nil
    scanState.buySentTime = 0
    scanState.pendingInspectItem = nil
    scanState.inspectSentTime = 0
    scanState.activePurchase = nil
    scanState.replicateTotal = 0
    scanState.replicateExpectedTotal = 0
    scanState.replicateIndex = 0
    scanState.replicateRetryQueue = {}
    scanState.replicateRetryNext = {}
    scanState.replicateRetryIndex = 1
    scanState.replicateRetryPass = 0
    scanState.replicateRetryWaitUntil = 0
    scanState.replicateRetryInitial = 0
    scanState.replicateRetryResolved = 0
    scanState.replicateGearCount = 0
    scanState.replicateStageItems = nil
    scanState.fullScanMaxPct = 0
    ResetResolveState()
    if AGS.UI and AGS.UI.SetFullScanProgress then
        AGS.UI:SetFullScanProgress(false, 0)
    end
end

local function ReportFullScanProgress(pct, statusText)
    local p = math.max(scanState.fullScanMaxPct or 0, math.min(99, math.floor(pct or 0)))
    scanState.fullScanMaxPct = p
    if AGS.UI then
        if AGS.UI.SetFullScanProgress then AGS.UI:SetFullScanProgress(true, p) end
        if statusText and AGS.UI.SetStatus then AGS.UI:SetStatus(statusText) end
    end
end

function AGS:StartFullScan()
    if not C_AuctionHouse or not C_AuctionHouse.ReplicateItems then
        if self.UI then self.UI:SetStatus(L.STATUS_AH_UNAVAILABLE or "Auction House API unavailable.") end
        return false
    end
    if self.IsFullScanning then return false end

    ResetScanState()
    self.IsFullScanning = true
    scanState.phase = SCAN_STATE_REPLICATE_WAIT
    scanState.lastRequestTime = GetTime()
    scanState.replicateGearCount = 0

    ReportFullScanProgress(5, L.STATUS_FULL_SCAN_WAIT or "Waiting for Auction House full item list...")
    C_AuctionHouse.ReplicateItems()
    return true
end

function AGS:StartSearch(forceRefresh)
    if not C_AuctionHouse or not C_AuctionHouse.SendBrowseQuery then
        if self.UI then self.UI:SetStatus(L.STATUS_AH_UNAVAILABLE or "Auction House API unavailable.") end
        return
    end

    self.Results = {}
    self.RawResults = {}
    ResetScanState()
    self.IsScanning = true
    scanState.lastQuery = nil
    scanState.forceRefreshPrices = (forceRefresh == true) or (GetSettings().refreshPricesOnSearch == true)

    if self.UI and self.UI.UpdateResults then
        self.UI:UpdateResults()
    end
    if self.UI and self.UI.SetStatus then
        self.UI:SetStatus(L.STATUS_SENDING or "Sending query to Auction House...")
    end

    local fl = self.Filters
    local ahFilters = {}
    if fl.usableOnly and Enum.AuctionHouseFilter and Enum.AuctionHouseFilter.UsableOnly then
        table.insert(ahFilters, Enum.AuctionHouseFilter.UsableOnly)
    end
    if Enum.AuctionHouseFilter and Enum.AuctionHouseFilter.PoorQuality then
        local minQ
        if fl.qualityIndex and fl.qualityIndex > 0 then
            minQ = (fl.qualityIndex - 1) + Enum.AuctionHouseFilter.PoorQuality
        elseif fl.upgradesOnly and self:HasPawn() then
            -- Grey items have zero combat stats and cannot be Pawn upgrades
            minQ = Enum.AuctionHouseFilter.CommonQuality or (Enum.AuctionHouseFilter.PoorQuality + 1)
        else
            -- Send full [Poor..Artifact] range when "Any" is chosen, matching TSM's working Forever query builder
            minQ = Enum.AuctionHouseFilter.PoorQuality
        end
        local maxQ = Enum.AuctionHouseFilter.ArtifactQuality or (Enum.AuctionHouseFilter.PoorQuality + 6)
        for q = minQ, maxQ do
            table.insert(ahFilters, q)
        end
    end

    local query = {
        searchString = fl.name or "",
        minLevel = (fl.minLevel and fl.minLevel > 0) and fl.minLevel or 0,
        maxLevel = (fl.maxLevel and fl.maxLevel > 0) and fl.maxLevel or 0,
        filters = ahFilters,
        itemClassFilters = BuildClassFilters(),
        sorts = {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
            { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false },
        },
    }

    scanState.lastQuery = query
    DispatchBrowseOrWait(query)
end

---------------------------------------------------------------------------
-- Quick-Buy (Hardware-event safe two-click flow: Search -> Confirm Buy)
---------------------------------------------------------------------------
local function ItemKeysMatch(a, b)
    if not a or not b or a.itemID ~= b.itemID then return false end
    local lvlA, lvlB = a.itemLevel or 0, b.itemLevel or 0
    if lvlA ~= 0 and lvlB ~= 0 and lvlA ~= lvlB then return false end
    if (a.itemSuffix or 0) ~= (b.itemSuffix or 0) then return false end
    return true
end

local function SendPriceSearchQuery(itemKey)
    C_AuctionHouse.SendSearchQuery(itemKey, {
        { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false }
    }, false)
end

function AGS:InspectItem(item)
    if not item or not item.itemKey or item.resolvedItemLink then return false end
    if self.IsScanning or self.IsFullScanning or scanState.pendingBuyItem then return false end
    if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then return false end
    if AuctionHouseFrame and AuctionHouseFrame.IsShown and not AuctionHouseFrame:IsShown() then return false end

    if scanState.pendingResolveItem == item or scanState.pendingInspectItem == item then
        return true
    end
    if scanState.pendingResolveItem or scanState.pendingInspectItem or not IsAHReady() then
        for i = #scanState.resolveQueue, 1, -1 do
            if scanState.resolveQueue[i] == item then
                table.remove(scanState.resolveQueue, i)
            end
        end
        item.inspectQueried = false
        table.insert(scanState.resolveQueue, 1, item)
        return true
    end
    if item.inspectQueried then return false end

    item.inspectQueried = true
    scanState.pendingInspectItem = item
    scanState.inspectSentTime = GetTime()
    SendPriceSearchQuery(item.itemKey)
    return true
end

function AGS:QuickBuyOrInspect(item)
    if not item or not item.itemKey then return end
    if AuctionHouseFrame and AuctionHouseFrame.IsShown and not AuctionHouseFrame:IsShown() then
        if self.UI then self.UI:SetStatus(L.STATUS_OPEN_AH_BUY or "Open the Auction House to buy items.") end
        return
    end

    -- Click 2: PlaceBid MUST execute directly inside OnClick (#hwevent protected on Forever)
    if item.readyAuctionID and item.readyBuyoutAmount and item.readyBuyoutAmount > 0 then
        local auctionID = item.readyAuctionID
        local amount = item.readyBuyoutAmount
        item.readyAuctionID = nil
        item.readyBuyoutAmount = nil
        scanState.activePurchase = { auctionID = auctionID, amount = amount, item = item, time = GetTime() }
        C_AuctionHouse.PlaceBid(auctionID, amount)
        if self.UI then
            self.UI:SetStatus(string.format(L.STATUS_BUYOUT_SENDING or "Sending buyout for %s (%s)...", item.link or item.name, GetMoneyString(amount, true)))
            if self.UI.UpdateResults then self.UI:UpdateResults() end
        end
        return
    end

    -- Click 1: Fetch cheapest exact listing to resolve auctionID & buyoutAmount
    scanState.pendingBuyItem = item
    scanState.buySentTime = GetTime()
    SendPriceSearchQuery(item.itemKey)
    if self.UI then
        self.UI:SetStatus(string.format(L.STATUS_FETCHING_CHEAPEST or "Fetching cheapest listing for %s...", item.link or item.name))
    end
end

---------------------------------------------------------------------------
-- Background Auto-Resolution & Batched Processing OnUpdate
---------------------------------------------------------------------------
local function UpdateResolveStatus()
    if AGS.IsScanning or scanState.pendingBuyItem or not AGS.UI or not AGS.UI.SetStatus then return end
    if scanState.pendingRefresh or #scanState.refreshQueue > 0 then
        AGS.UI:SetStatus(string.format(L.STATUS_REFRESHING or "Refreshing live prices... (%d / %d)", scanState.refreshDone or 0, scanState.refreshTotal or 0))
        return
    end
    local remaining = #scanState.resolveQueue + (scanState.pendingResolveItem and 1 or 0)
    if remaining > 0 then
        AGS.UI:SetStatus(string.format(L.STATUS_RESOLVING or "Found %d matches - resolving %d item stats...", #AGS.Results, remaining))
    elseif (scanState.refreshTotal or 0) > 0 then
        scanState.refreshTotal = 0
        scanState.refreshDone = 0
        AGS.UI:SetStatus(string.format(L.STATUS_REFRESH_DONE or "Refreshed live prices (%d matching items).", #AGS.Results))
    else
        AGS.UI:SetStatus(string.format(L.STATUS_COMPLETE or "Scan complete. Found %d matching gear items.", #AGS.Results))
    end
end

local function BuildItemKeySig(itemKey)
    if not itemKey or not itemKey.itemID then return nil end
    return tostring(itemKey.itemID) .. ":" .. tostring(itemKey.itemLevel or 0) .. ":" .. tostring(itemKey.itemSuffix or 0)
end

local function InvalidateCachedPricesForItemKey(itemKey)
    if not itemKey or not itemKey.itemID then return end
    local rc = memoryRealmCache or GetRealmCache()
    local bucket = rc.items[itemKey.itemID]
    if not bucket then return end
    local keyIlvl = itemKey.itemLevel or 0
    for _, entry in pairs(bucket) do
        if type(entry) == "table" and (keyIlvl == 0 or (entry.ilvl or 0) == 0 or entry.ilvl == keyIlvl) then
            entry.price = 0
        end
    end
end

function AGS:RefreshCurrentResults(keepResolveQueue)
    if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
        if self.UI then self.UI:SetStatus(L.STATUS_AH_UNAVAILABLE or "Auction House API unavailable.") end
        return false
    end
    if AuctionHouseFrame and AuctionHouseFrame.IsShown and not AuctionHouseFrame:IsShown() then
        if self.UI then self.UI:SetStatus(L.STATUS_OPEN_AH_BUY or "Open the Auction House to buy items.") end
        return false
    end
    if self.IsScanning or self.IsFullScanning then return false end

    if #self.RawResults == 0 then
        self:StartSearch(true)
        return true
    end

    scanState.refreshQueue = {}
    scanState.pendingRefresh = nil
    scanState.refreshTotal = 0
    scanState.refreshDone = 0
    if not keepResolveQueue then
        scanState.resolveQueue = {}
        scanState.pendingResolveItem = nil
        scanState.resolveCandidates = {}
    end

    local seen = {}
    local maxItems = scanState.resolveMaxPerScan or 250
    local function EnqueueList(list)
        for _, item in ipairs(list) do
            if #scanState.refreshQueue >= maxItems then break end
            if item and item.itemKey then
                item.readyAuctionID = nil
                item.readyBuyoutAmount = nil
                local sig = BuildItemKeySig(item.itemKey)
                if sig and not seen[sig] then
                    seen[sig] = true
                    InvalidateCachedPricesForItemKey(item.itemKey)
                    table.insert(scanState.refreshQueue, { itemKey = item.itemKey, sig = sig })
                end
            end
        end
    end

    EnqueueList(self.Results)
    EnqueueList(self.RawResults)
    for _, item in ipairs(self.RawResults) do
        item.readyAuctionID = nil
        item.readyBuyoutAmount = nil
    end

    if #scanState.refreshQueue == 0 then
        UpdateResolveStatus()
        return false
    end

    scanState.refreshTotal = #scanState.refreshQueue
    scanState.refreshDone = 0
    scanState.resolveWaitUntil = GetTime()

    if not scanState.pendingBuyItem and not scanState.pendingInspectItem and not scanState.pendingResolveItem and IsAHReady() then
        local first = table.remove(scanState.refreshQueue, 1)
        if first then
            scanState.pendingRefresh = { itemKey = first.itemKey, sig = first.sig, sentTime = GetTime(), retries = 0 }
            SendPriceSearchQuery(first.itemKey)
        end
    end
    UpdateResolveStatus()
    return true
end

local function QueueResolveCandidate(item, priority)
    if not item or item._resolveQueued then return end
    item._resolveQueued = true
    item._resolvePriority = priority
    table.insert(scanState.resolveCandidates, item)
end

local function StartResolveQueue()
    local candidates = scanState.resolveCandidates
    scanState.resolveCandidates = {}
    if #candidates == 0 then
        UpdateResolveStatus()
        return
    end

    local inResults = {}
    for _, it in ipairs(AGS.Results) do
        inResults[it] = true
    end

    table.sort(candidates, function(a, b)
        local rankA = (a._resolvePriority == 1 and inResults[a]) and 1 or ((a._resolvePriority == 1) and 2 or 3)
        local rankB = (b._resolvePriority == 1 and inResults[b]) and 1 or ((b._resolvePriority == 1) and 2 or 3)
        if rankA ~= rankB then return rankA < rankB end
        return (a.buyoutPrice or 0) < (b.buyoutPrice or 0)
    end)

    scanState.resolveQueue = {}
    local limit = math.min(#candidates, scanState.resolveMaxPerScan or 45)
    for i = 1, limit do
        local it = candidates[i]
        if it and not it.resolvedItemLink and not it.inspectFailed and not it.inspectQueried then
            table.insert(scanState.resolveQueue, it)
        end
    end

    scanState.resolveWaitUntil = GetTime() + 0.15
    UpdateResolveStatus()
end

local function FinishBrowseScan()
    local wantRefresh = scanState.forceRefreshPrices
    scanState.forceRefreshPrices = false
    AGS.IsScanning = false
    scanState.phase = SCAN_STATE_IDLE
    AGS:SortResults()
    StartResolveQueue()
    if wantRefresh and #AGS.RawResults > 0 then
        AGS:RefreshCurrentResults(true)
    end
end

local function ProcessPendingHyperlinks(now)
    if #scanState.pendingHyperlinkItems == 0 then return end
    for i = #scanState.pendingHyperlinkItems, 1, -1 do
        local item = scanState.pendingHyperlinkItems[i]
        if not item or item.resolvedItemLink or not item.pendingHyperlink then
            table.remove(scanState.pendingHyperlinkItems, i)
        elseif (item._nextHyperlinkRetry or 0) <= now then
            if ApplyResolvedItemLink(item, item.pendingHyperlink) then
                table.remove(scanState.pendingHyperlinkItems, i)
                OnItemResolved(item)
            elseif (item._hyperlinkRetries or 0) >= 8 then
                table.remove(scanState.pendingHyperlinkItems, i)
                item.pendingHyperlink = nil
                item.inspectFailed = true
            else
                item._hyperlinkRetries = (item._hyperlinkRetries or 0) + 1
                item._nextHyperlinkRetry = now + 0.18
            end
        end
    end
end

local function ProcessResolveQueue(now)
    if AGS.IsScanning or AGS.IsFullScanning then return end
    if AuctionHouseFrame and AuctionHouseFrame.IsShown and not AuctionHouseFrame:IsShown() then
        if #scanState.resolveQueue > 0 or scanState.pendingResolveItem
            or scanState.pendingBuyItem or scanState.pendingInspectItem or scanState.activePurchase then
            scanState.pendingBuyItem = nil
            scanState.buySentTime = 0
            scanState.pendingInspectItem = nil
            scanState.inspectSentTime = 0
            scanState.activePurchase = nil
            ResetResolveState()
        end
        return
    end

    if scanState.activePurchase and scanState.activePurchase.time > 0 and (now - scanState.activePurchase.time) > 4.0 then
        scanState.activePurchase = nil
    end

    if scanState.pendingBuyItem and scanState.buySentTime > 0 and (now - scanState.buySentTime) > 2.5 then
        local timedOutBuy = scanState.pendingBuyItem
        scanState.pendingBuyItem = nil
        scanState.buySentTime = 0
        if AGS.UI then
            AGS.UI:SetStatus(string.format(L.STATUS_NO_BUYOUT or "No active buyout listing found for %s.", timedOutBuy.link or timedOutBuy.name))
        end
    end

    if scanState.pendingInspectItem and scanState.inspectSentTime > 0 and (now - scanState.inspectSentTime) > 2.5 then
        scanState.pendingInspectItem.inspectFailed = true
        scanState.pendingInspectItem = nil
        scanState.inspectSentTime = 0
    end

    if scanState.pendingRefresh and scanState.pendingRefresh.sentTime > 0 and (now - scanState.pendingRefresh.sentTime) > 2.5 then
        scanState.pendingRefresh = nil
        scanState.refreshDone = (scanState.refreshDone or 0) + 1
        scanState.resolveWaitUntil = now + 0.12
        UpdateResolveStatus()
    end

    if scanState.pendingBuyItem or scanState.pendingInspectItem or scanState.pendingRefresh then return end

    if scanState.pendingResolveItem then
        if now - scanState.resolveSentTime > 2.5 then
            scanState.pendingResolveItem.inspectFailed = true
            scanState.pendingResolveItem = nil
            scanState.resolveWaitUntil = now + 0.12
            UpdateResolveStatus()
        end
        return
    end

    if #scanState.refreshQueue > 0 then
        if now < scanState.resolveWaitUntil or not IsAHReady() then return end
        local nextRefresh = table.remove(scanState.refreshQueue, 1)
        if nextRefresh and nextRefresh.itemKey then
            if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
                scanState.refreshQueue = {}
                UpdateResolveStatus()
                return
            end
            scanState.pendingRefresh = { itemKey = nextRefresh.itemKey, sig = nextRefresh.sig, sentTime = now, retries = nextRefresh.retries or 0 }
            SendPriceSearchQuery(nextRefresh.itemKey)
            UpdateResolveStatus()
            return
        end
    end

    if #scanState.resolveQueue == 0 then return end
    if now < scanState.resolveWaitUntil or not IsAHReady() then return end

    while #scanState.resolveQueue > 0 do
        local nextItem = table.remove(scanState.resolveQueue, 1)
        if nextItem and not nextItem.resolvedItemLink and not nextItem.inspectFailed
            and not nextItem.inspectQueried and not nextItem.pendingHyperlink then
            if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
                scanState.resolveQueue = {}
                break
            end
            nextItem.inspectQueried = true
            scanState.pendingResolveItem = nextItem
            scanState.resolveSentTime = now
            scanState.resolveCount = scanState.resolveCount + 1
            SendPriceSearchQuery(nextItem.itemKey)
            UpdateResolveStatus()
            return
        end
    end
    UpdateResolveStatus()
end

local function CloneItemForVariant(baseItem, variant)
    local clone = {}
    for k, v in pairs(baseItem) do
        clone[k] = v
    end
    clone.parsed = baseItem.parsed
    clone.unusable = baseItem.unusable
    if not scanState.forceRefreshPrices and variant.price and variant.price > (clone.buyoutPrice or 0) then
        clone.buyoutPrice = variant.price
    end
    clone.resolvedItemLink = nil
    clone.link = variant.link
    if variant.name and variant.name ~= "" then
        clone.name = variant.name
    end
    return clone
end

local function EnqueueResolvedOrInspectable(item)
    if PassesBaseFilter(item, true) then
        if PassesStatFilters(item) then
            ApplyPawnUpgrade(item, item.resolvedItemLink or item.sampleLink or item.link)
            table.insert(AGS.RawResults, item)
            if not AGS.Filters.upgradesOnly or (item.pawnUpgrade or 0) > 0 then
                table.insert(AGS.Results, item)
            end
            if NeedsStatsInspect(item) then
                QueueResolveCandidate(item, 1)
            end
        elseif NeedsStatsInspect(item) and #AGS.Filters.stats > 0
            and SuffixMightMatchStats(item.name, AGS.Filters.stats, item.parsed) then
            item._deferredCandidate = true
            QueueResolveCandidate(item, 2)
        end
    end
end

local function ProcessBrowseItemWithCache(item)
    local pawnFast = CanUsePawnFastPath()
    local singleLiveSample = ((item.totalQuantity or 0) == 1) and item.sampleLink and item.sampleLink ~= ""
    local variants = item._cachedVariants or ((not singleLiveSample) and LookupCachedVariants(item.itemID, item.ilvl, item.name) or nil)
    item._cachedVariants = nil
    if not variants or #variants == 0 then
        if item.sampleLink and item.sampleLink ~= "" and not item.resolvedItemLink then
            if pawnFast then
                ApplyPawnUpgrade(item, item.sampleLink)
                if not item.pawnUpgrades then return end
            end
            ApplyResolvedItemLink(item, item.sampleLink, false, true)
        elseif item.resolvedItemLink and item.sampleLink then
            RecordCachedLink(item.itemID, item.resolvedItemLink, item.ilvl, item.buyoutPrice, item.name)
        end
        EnqueueResolvedOrInspectable(item)
        return
    end

    local fl = AGS.Filters
    local isSingle = (#variants == 1)
    for _, v in ipairs(variants) do
        local useCachedPrice = (not scanState.forceRefreshPrices) and (not isSingle) and v.price and v.price > (item.buyoutPrice or 0)
        local vPrice = useCachedPrice and v.price or (item.buyoutPrice or 0)
        local priceOK = (not fl.maxBuyout or fl.maxBuyout <= 0 or vPrice <= fl.maxBuyout)
        local statOK = true
        if priceOK and #fl.stats > 0 then
            -- If exact rolled stats are already in ItemDB, skip suffix-name guessing so hybrid base+suffix items are never dropped
            local dbPeek = LookupItemDB(v.link, item.ilvl, item.classID, item.subClassID, true)
            if not dbPeek and v.name and v.name ~= "" then
                statOK = SuffixMightMatchStats(v.name, fl.stats, item.parsed)
            end
        end
        if priceOK and statOK then
            local pPct, pScale, pExisting, pUpgrades
            if pawnFast then
                pPct, pScale, pExisting, pUpgrades = EvaluatePawnUpgrade(v.link, item.itemID)
            end
            if not pawnFast or pUpgrades then
                local target = isSingle and item or CloneItemForVariant(item, v)
                if pUpgrades then
                    target.pawnUpgrade = pPct
                    target.pawnScale = pScale
                    target.pawnExisting = pExisting
                    target.pawnUpgrades = pUpgrades
                end
                ApplyResolvedItemLink(target, v.link, true, true)
                EnqueueResolvedOrInspectable(target)
            end
        end
    end
end

local function QueueDBWarmup()
    local rc = memoryRealmCache or GetRealmCache()
    local db = memoryItemDB or GetItemDB()
    local queue = {}
    local seen = {}
    for itemID, bucket in pairs(rc.items) do
        if type(bucket) == "table" then
            for _, entry in pairs(bucket) do
                if type(entry) == "table" and entry.link then
                    local vkey = ExtractVariantKey(entry.link)
                    if vkey and not seen[vkey] and not db.items[vkey] then
                        seen[vkey] = true
                        table.insert(queue, { itemID = itemID, link = entry.link, ilvl = entry.ilvl or 0 })
                    end
                end
            end
        end
    end
    scanState.dbWarmQueue = queue
    scanState.dbWarmIndex = 1
end

local function ProcessDBWarmup()
    local queue = scanState.dbWarmQueue
    if not queue or #queue == 0 or scanState.dbWarmIndex > #queue then return end
    if AGS.IsScanning or AGS.IsFullScanning or scanState.pendingBuyItem then return end
    if InCombatLockdown and InCombatLockdown() then return end

    local profStop = debugprofilestop
    local budgetStart = profStop and profStop() or nil
    local maxPerFrame = 6
    local endIdx = math.min(scanState.dbWarmIndex + maxPerFrame - 1, #queue)
    local processed = scanState.dbWarmIndex - 1
    for i = scanState.dbWarmIndex, endIdx do
        local job = queue[i]
        if job and job.link then
            local classID, subClassID
            if job.itemID and C_Item and C_Item.GetItemInfoInstant then
                classID, subClassID = select(6, C_Item.GetItemInfoInstant(job.itemID))
            end
            GetOrParseHyperlink(job.link, job.ilvl, classID, subClassID)
        end
        processed = i
        if budgetStart and i < endIdx and (profStop() - budgetStart) >= 4 then
            break
        end
    end
    scanState.dbWarmIndex = processed + 1
    if scanState.dbWarmIndex > #queue then
        scanState.dbWarmQueue = {}
        scanState.dbWarmIndex = 1
    end
end

local function FinishFullReplicateScan()
    local rc = memoryRealmCache or GetRealmCache()
    if scanState.replicateStageItems and (scanState.replicateTotal or 0) > 0 then
        rc.items = scanState.replicateStageItems
        local stagedTotal = 0
        for _, bucket in pairs(rc.items) do
            for _ in pairs(bucket) do
                stagedTotal = stagedTotal + 1
            end
        end
        rc.variantCount = stagedTotal
    end
    scanState.replicateStageItems = nil
    if (rc.variantCount or 0) > CACHE_MAX_ITEMS then
        PruneLinkCache()
    end
    rc.scanTime = GetNowEpoch()
    if (scanState.replicateTotal or 0) > 0 then
        rc.lastReplicateTotal = scanState.replicateTotal
    end
    local cachedTotal = AGS:GetSnapshotInfo()
    local added = scanState.replicateGearCount or 0
    AGS.IsFullScanning = false
    scanState.phase = SCAN_STATE_IDLE
    scanState.replicateRetryQueue = {}
    QueueDBWarmup()
    if AGS.UI then
        if AGS.UI.SetFullScanProgress then AGS.UI:SetFullScanProgress(false, 0) end
        if AGS.UI.SetStatus and not AGS.IsScanning then
            AGS.UI:SetStatus(string.format(L.STATUS_FULL_SCAN_DONE or "Full AH scan ready (%d items cached, %d total). Click Search.", added, cachedTotal))
        end
    end
end

local function ProcessReplicateIndices(now)
    if scanState.replicateTotal <= 0 then
        FinishFullReplicateScan()
        return
    end

    local getInfo = C_AuctionHouse and C_AuctionHouse.GetReplicateItemInfo
    local getLink = C_AuctionHouse and C_AuctionHouse.GetReplicateItemLink
    if not getInfo or not getLink then
        FinishFullReplicateScan()
        return
    end

    -- Phase A: Scan primary replicate index range (500/frame, skipping non-equipment instantly)
    if scanState.replicateIndex < scanState.replicateTotal then
        local startIdx = scanState.replicateIndex
        local endIdx = math.min(startIdx + 499, scanState.replicateTotal - 1)
        for idx = startIdx, endIdx do
            local info = { getInfo(idx) }
            local itemID = info[17]
            if itemID and IsEquipmentItem(itemID) and (not C_Item or not C_Item.DoesItemExistByID or C_Item.DoesItemExistByID(itemID)) then
                local link = getLink(idx)
                local hasAll = info[18]
                local buyout = info[10] or 0
                if link and link ~= "" and hasAll ~= false then
                    if RecordCachedLink(itemID, link, 0, buyout, info[1], scanState.replicateStageItems) then
                        scanState.replicateGearCount = scanState.replicateGearCount + 1
                    end
                else
                    if C_Item and C_Item.RequestLoadItemDataByID then
                        C_Item.RequestLoadItemDataByID(itemID)
                    end
                    table.insert(scanState.replicateRetryQueue, { idx = idx, itemID = itemID, ilvl = 0, buyout = buyout, name = info[1] })
                end
            end
        end
        scanState.replicateIndex = endIdx + 1
        local denom = math.max(scanState.replicateTotal, scanState.replicateExpectedTotal or 0, 1)
        local pct = 5 + math.floor((scanState.replicateIndex / denom) * 55)
        ReportFullScanProgress(pct, string.format("%d%% – " .. (L.STATUS_FULL_SCAN_PROCESS or "Caching equipment... (%d / %d, %d gear)"), pct, scanState.replicateIndex, denom, scanState.replicateGearCount))
        if scanState.replicateIndex >= scanState.replicateTotal and #scanState.replicateRetryQueue > 0 then
            scanState.replicateRetryResolved = scanState.replicateRetryResolved or 0
            scanState.replicateRetryInitial = math.max(scanState.replicateRetryInitial or 0, scanState.replicateRetryResolved + #scanState.replicateRetryQueue)
            scanState.replicateRetryWaitUntil = now + 0.25
            ReportFullScanProgress(60, string.format("60%% – " .. (L.STATUS_FULL_SCAN_RESOLVE or "Loading item details... (%d / %d, %d gear)"), 0, scanState.replicateRetryInitial, scanState.replicateGearCount))
        elseif scanState.replicateIndex >= scanState.replicateTotal then
            FinishFullReplicateScan()
        end
        return
    end

    -- Phase B: Retry uncached equipment links across timed, frame-sliced passes
    local retryQueue = scanState.replicateRetryQueue
    if #retryQueue > 0 and scanState.replicateRetryPass < 4 then
        if now < scanState.replicateRetryWaitUntil then return end
        local startIdx = scanState.replicateRetryIndex or 1
        if startIdx == 1 then
            scanState.replicateRetryNext = {}
        end
        local remaining = scanState.replicateRetryNext
        local endIdx = math.min(startIdx + 499, #retryQueue)
        for i = startIdx, endIdx do
            local entry = retryQueue[i]
            local info = { getInfo(entry.idx) }
            local link = getLink(entry.idx)
            if link and link ~= "" and info[18] ~= false then
                scanState.replicateRetryResolved = (scanState.replicateRetryResolved or 0) + 1
                if RecordCachedLink(entry.itemID, link, entry.ilvl, entry.buyout, entry.name, scanState.replicateStageItems) then
                    scanState.replicateGearCount = scanState.replicateGearCount + 1
                end
            elseif not (C_Item and C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(entry.itemID)) then
                table.insert(remaining, entry)
            end
        end
        local initN = math.max(1, scanState.replicateRetryInitial or #retryQueue)
        local resolvedFrac = (scanState.replicateRetryResolved or 0) / initN
        local passFrac = ((scanState.replicateRetryPass or 0) + (endIdx / math.max(1, #retryQueue))) / 4
        local pct = 60 + math.floor(math.min(1, math.max(resolvedFrac, passFrac * 0.92)) * 38)
        ReportFullScanProgress(pct, string.format("%d%% – " .. (L.STATUS_FULL_SCAN_RESOLVE or "Loading item details... (%d / %d, %d gear)"), pct, scanState.replicateRetryResolved or 0, initN, scanState.replicateGearCount))
        if endIdx < #retryQueue then
            scanState.replicateRetryIndex = endIdx + 1
            return
        end
        scanState.replicateRetryPass = scanState.replicateRetryPass + 1
        scanState.replicateRetryQueue = remaining
        scanState.replicateRetryNext = {}
        scanState.replicateRetryIndex = 1
        if #remaining > 0 and scanState.replicateRetryPass < 4 then
            scanState.replicateRetryWaitUntil = now + 0.25
            return
        end
    end

    FinishFullReplicateScan()
end

local function ProcessAuctionatorIngest()
    local queue = scanState.auctionatorIngestQueue
    if not queue then return end

    local startIdx = scanState.auctionatorIngestIndex
    local total = #queue
    local endIdx = math.min(startIdx + 249, total)
    for idx = startIdx, endIdx do
        local row = queue[idx]
        local info = row and row.replicateInfo
        local itemID = info and info[17]
        if itemID and row.itemLink and IsEquipmentItem(itemID) then
            local buyout = info[10] or 0
            if RecordCachedLink(itemID, row.itemLink, 0, buyout, info[1], scanState.auctionatorStageItems) then
                scanState.auctionatorIngestCount = scanState.auctionatorIngestCount + 1
            end
        end
    end

    scanState.auctionatorIngestIndex = endIdx + 1
    if scanState.auctionatorIngestIndex > total then
        scanState.auctionatorIngestQueue = nil
        scanState.auctionatorIngestIndex = 0
        local rc = memoryRealmCache or GetRealmCache()
        if scanState.auctionatorStageItems then
            rc.items = scanState.auctionatorStageItems
            local stagedTotal = 0
            for _, bucket in pairs(rc.items) do
                for _ in pairs(bucket) do
                    stagedTotal = stagedTotal + 1
                end
            end
            rc.variantCount = stagedTotal
        end
        scanState.auctionatorStageItems = nil
        if (rc.variantCount or 0) > CACHE_MAX_ITEMS then
            PruneLinkCache()
        end
        rc.scanTime = GetNowEpoch()
        QueueDBWarmup()
        local added = scanState.auctionatorIngestCount or 0
        scanState.auctionatorIngestCount = 0
        if AGS.UI and AGS.UI.SetStatus and not AGS.IsScanning and not AGS.IsFullScanning and not scanState.pendingBuyItem then
            AGS.UI:SetStatus(string.format(L.STATUS_FULL_SCAN_AUCTIONATOR or "Captured %d gear items from Auctionator scan.", added))
        end
    end
end

local auctionatorHooked = false
local function TryHookAuctionator()
    if auctionatorHooked then return end
    local Auc = _G["Auctionator"]
    if not Auc or not Auc.EventBus or not Auc.EventBus.Register then return end
    if not Auc.FullScan or not Auc.FullScan.Events or not Auc.FullScan.Events.ScanComplete then return end

    auctionatorHooked = true
    Auc.EventBus:Register({
        ReceiveEvent = function(_, eventName, scanData)
            if eventName == Auc.FullScan.Events.ScanComplete and type(scanData) == "table" and #scanData > 0 then
                scanState.auctionatorIngestQueue = scanData
                scanState.auctionatorIngestIndex = 1
                scanState.auctionatorIngestCount = 0
                scanState.auctionatorStageItems = {}
            end
        end
    }, { Auc.FullScan.Events.ScanComplete })
end

local function BeginReplicateProcess(total)
    local rc = memoryRealmCache or GetRealmCache()
    scanState.replicateTotal = total
    scanState.replicateExpectedTotal = math.max(total, (rc and rc.lastReplicateTotal) or 0)
    scanState.replicateIndex = 0
    scanState.replicateRetryQueue = {}
    scanState.replicateRetryNext = {}
    scanState.replicateRetryIndex = 1
    scanState.replicateRetryPass = 0
    scanState.replicateRetryWaitUntil = 0
    scanState.replicateRetryInitial = 0
    scanState.replicateRetryResolved = 0
    scanState.replicateStageItems = {}
    scanState.phase = SCAN_STATE_REPLICATE_PROCESS
end

local function OnUpdate(self, elapsed)
    local now = GetTime()
    ProcessAuctionatorIngest()
    ProcessPendingHyperlinks(now)
    ProcessResolveQueue(now)
    ProcessDBWarmup()

    if AGS.IsFullScanning then
        if scanState.phase == SCAN_STATE_REPLICATE_WAIT then
            if now - scanState.lastRequestTime > 12.0 then
                local existingTotal = (C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems()) or 0
                if existingTotal > 0 then
                    BeginReplicateProcess(existingTotal)
                else
                    AGS.IsFullScanning = false
                    scanState.phase = SCAN_STATE_IDLE
                    if AGS.UI then
                        if AGS.UI.SetFullScanProgress then AGS.UI:SetFullScanProgress(false, 0) end
                        if AGS.UI.SetStatus then AGS.UI:SetStatus(L.STATUS_FULL_SCAN_FAILED or "Full AH scan timed out or on cooldown. Use Search or retry.") end
                    end
                end
            end
        elseif scanState.phase == SCAN_STATE_REPLICATE_PROCESS then
            ProcessReplicateIndices(now)
        end
        return
    end

    if not AGS.IsScanning then return end

    if scanState.phase == SCAN_STATE_BROWSING or scanState.phase == SCAN_STATE_THROTTLED then
        if now - scanState.lastRequestTime > 15.0 then
            ResetScanState()
            if AGS.UI then AGS.UI:SetStatus(L.STATUS_TIMED_OUT or "Scan timed out. Try again.") end
        end
        return
    end

    if scanState.phase == SCAN_STATE_PROCESSING then
        if scanState.retryWaitUntil > 0 and now < scanState.retryWaitUntil then
            return
        end
        scanState.retryWaitUntil = 0

        local batch = scanState.pendingResults
        local startIdx = scanState.batchIndex
        local profStop = debugprofilestop
        local budgetStart = profStop and profStop() or nil
        local maxPerFrame = budgetStart and 120 or scanState.batchPerFrame
        local endIdx = math.min(startIdx + maxPerFrame - 1, #batch)
        local processedUntil = startIdx - 1

        for i = startIdx, endIdx do
            local item = BuildBrowseItem(batch[i])
            if item == false then
                local tries = (batch[i]._retryCount or 0) + 1
                if tries < 5 then
                    batch[i]._retryCount = tries
                    table.insert(scanState.retryQueue, batch[i])
                end
            elseif item then
                ProcessBrowseItemWithCache(item)
            end
            processedUntil = i
            if budgetStart and i < endIdx and (profStop() - budgetStart) >= 10 then
                break
            end
        end

        scanState.batchIndex = processedUntil + 1

        if scanState.batchIndex > #batch then
            if not C_AuctionHouse.HasFullBrowseResults() then
                scanState.pendingResults = scanState.retryQueue
                scanState.retryQueue = {}
                scanState.batchIndex = (#scanState.pendingResults > 0) and 1 or 0
                if scanState.moreInFlight then
                    scanState.phase = SCAN_STATE_BROWSING
                else
                    DispatchBrowseOrWait(nil)
                end
                if scanState.phase == SCAN_STATE_BROWSING and AGS.UI then
                    AGS.UI:SetStatus(string.format(L.STATUS_SCAN_MORE or "Scanning more results... (%d matches so far)", #AGS.Results))
                end
            elseif #scanState.retryQueue > 0 then
                scanState.pendingResults = scanState.retryQueue
                scanState.retryQueue = {}
                scanState.batchIndex = 1
                scanState.retryWaitUntil = now + 0.18
                return
            else
                scanState.pendingResults = {}
                scanState.retryQueue = {}
                scanState.batchIndex = 0
                FinishBrowseScan()
            end
        else
            if AGS.UI then
                local statusFmt = CanUsePawnFastPath()
                    and (L.STATUS_CHECKING_PAWN or "Checking Pawn upgrades... (%d / %d, %d matches)")
                    or (L.STATUS_PARSING or "Parsing tooltips... (%d / %d, %d matches)")
                AGS.UI:SetStatus(string.format(statusFmt, scanState.batchIndex - 1, #batch, #AGS.Results))
            end
        end
    end
end

f:SetScript("OnUpdate", OnUpdate)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function QueueBrowseBatch(results)
    if not results or #results == 0 then
        if #scanState.pendingResults > 0 then
            if scanState.batchIndex == 0 then
                scanState.batchIndex = 1
            end
            scanState.retryWaitUntil = GetTime() + 0.18
            scanState.phase = SCAN_STATE_PROCESSING
            TryPipelineMoreBrowseResults()
        elseif C_AuctionHouse.HasFullBrowseResults() then
            FinishBrowseScan()
        end
        return
    end

    for _, r in ipairs(results) do
        table.insert(scanState.pendingResults, r)
    end
    if scanState.batchIndex == 0 then
        scanState.batchIndex = 1
    end
    scanState.phase = SCAN_STATE_PROCESSING
    TryPipelineMoreBrowseResults()
end

local function ItemLinksMatch(a, b)
    if not a or not b or a == "" or b == "" then return false end
    if a == b then return true end
    local vkA = ExtractVariantKey(a)
    local vkB = ExtractVariantKey(b)
    if vkA and vkB then
        return vkA == vkB
    end
    local payA = string.match(a, "|H(item:[^|]+)|h")
    local payB = string.match(b, "|H(item:[^|]+)|h")
    return payA ~= nil and payA == payB
end

local function ExtractLinkSuffixID(itemLink)
    local parts = SplitItemPayload(itemLink)
    if not parts then return 0 end
    return tonumber(parts[7]) or 0
end

local function CollectAndReconcileSearchResults(itemKey)
    local numResults = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    local list = {}
    local liveBestByVk = {}
    local liveLinkByVk = {}
    local buyoutCountByVk = {}
    local totalBuyoutCount = 0

    for i = 1, numResults do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info then
            table.insert(list, info)
            if info.itemLink and info.itemLink ~= "" then
                local vk = ExtractVariantKey(info.itemLink) or info.itemLink
                local buyout = info.buyoutAmount or 0
                if vk and info.auctionID and buyout > 0 then
                    totalBuyoutCount = totalBuyoutCount + 1
                    buyoutCountByVk[vk] = (buyoutCountByVk[vk] or 0) + 1
                    if not liveBestByVk[vk] or buyout < liveBestByVk[vk] then
                        liveBestByVk[vk] = buyout
                        liveLinkByVk[vk] = info.itemLink
                    end
                end
            end
        end
    end

    local isComplete = (C_AuctionHouse.HasFullSearchResults and C_AuctionHouse.HasFullSearchResults(itemKey))
        or (not C_AuctionHouse.HasFullSearchResults and numResults < 50)

    if itemKey and itemKey.itemID and IsEquipmentItem(itemKey.itemID) then
        local rc = memoryRealmCache or GetRealmCache()
        for vk, bestBuyout in pairs(liveBestByVk) do
            RecordCachedLink(itemKey.itemID, liveLinkByVk[vk], itemKey.itemLevel or 0, bestBuyout, nil, nil, true)
        end

        local bucket = isComplete and rc.items[itemKey.itemID] or nil
        if bucket then
            local keyIlvl = itemKey.itemLevel or 0
            local keySuffix = itemKey.itemSuffix or 0
            local keyInfo = (keySuffix ~= 0 and C_AuctionHouse.GetItemKeyInfo) and C_AuctionHouse.GetItemKeyInfo(itemKey) or nil
            local keyName = keyInfo and keyInfo.itemName and string.lower(keyInfo.itemName) or nil
            local removedAny = false
            for oldLink, oldEntry in pairs(bucket) do
                local vk = ExtractVariantKey(oldLink) or oldLink
                local ilvlMatch = (keyIlvl == 0) or ((oldEntry.ilvl or 0) == 0) or (oldEntry.ilvl == keyIlvl)
                if ilvlMatch and not liveBestByVk[vk] then
                    local suffixMatch = (keySuffix == 0)
                        or (ExtractLinkSuffixID(oldLink) == keySuffix)
                        or (keyName and oldEntry.name and string.lower(oldEntry.name) == keyName)
                    if suffixMatch then
                        bucket[oldLink] = nil
                        removedAny = true
                        if rc.variantCount and rc.variantCount > 0 then
                            rc.variantCount = rc.variantCount - 1
                        end
                    end
                end
            end
            if removedAny and next(bucket) == nil then
                rc.items[itemKey.itemID] = nil
            end
        end
    end

    return {
        list = list,
        numResults = numResults,
        isComplete = isComplete,
        buyoutCountByVk = buyoutCountByVk,
        totalBuyoutCount = totalBuyoutCount,
    }
end

local function PickMatchingSearchResult(collected, targetLink, requireBuyout, requireExactLink)
    local list = collected.list
    if collected.numResults == 0 then return nil, nil, 0 end

    local firstValid = nil
    local exactMatch = nil
    local firstBuyout = nil
    local exactBuyout = nil

    for i = 1, #list do
        local info = list[i]
        local hasBuyout = info.auctionID and info.buyoutAmount and info.buyoutAmount > 0
        local isExact = (targetLink and targetLink ~= "" and ItemLinksMatch(info.itemLink, targetLink)) and true or false
        if hasBuyout then
            if not firstBuyout then firstBuyout = info end
            if isExact and not exactBuyout then exactBuyout = info end
        end
        if not requireBuyout or hasBuyout then
            if not firstValid then firstValid = info end
            if isExact and not exactMatch then exactMatch = info end
        end
    end

    local chosen
    if requireExactLink then
        chosen = exactMatch
    elseif requireBuyout then
        chosen = exactMatch or firstValid
    else
        chosen = exactMatch or firstBuyout or firstValid or list[1]
    end

    local chosenBuyout
    if requireExactLink then
        chosenBuyout = exactBuyout
    else
        chosenBuyout = exactBuyout or firstBuyout
    end
    local matchCount = 0
    if chosenBuyout and chosenBuyout.itemLink and requireExactLink then
        local vk = ExtractVariantKey(chosenBuyout.itemLink) or chosenBuyout.itemLink
        matchCount = collected.buyoutCountByVk[vk] or 0
    else
        matchCount = collected.totalBuyoutCount or 0
    end
    return chosen, chosenBuyout, matchCount
end

local function ApplyLiveInspectResult(item, collected)
    local firstInfo, buyoutInfo = PickMatchingSearchResult(collected, item.link, false, false)
    if buyoutInfo and buyoutInfo.buyoutAmount and buyoutInfo.buyoutAmount > 0 then
        if item.buyoutPrice ~= buyoutInfo.buyoutAmount then
            item.buyoutPrice = buyoutInfo.buyoutAmount
            item._priceUpdated = true
        end
    end
    if firstInfo and firstInfo.itemLink then
        if ApplyResolvedItemLink(item, firstInfo.itemLink, true) then
            OnItemResolved(item)
        end
    else
        item.inspectFailed = true
    end
end

local function InitAuctionHouseSession()
    TryHookAuctionator()
    if AGS.UI and AGS.UI.Initialize and not AGS.UI.initialized then
        C_Timer.After(0.05, function() AGS.UI:Initialize() end)
    end
end

f:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local loadedName = ...
        if loadedName == addonName then
            GetSettings()
            PruneLinkCache()
            PruneItemDB()
            BuildSuffixLookupTable()
            TryHookAuctionator()
            TryHookPawn()
            if AGS.UI and AGS.UI.RegisterSettings then
                AGS.UI:RegisterSettings()
            end
        elseif loadedName == "Auctionator" then
            TryHookAuctionator()
        elseif loadedName == "Pawn" then
            TryHookPawn()
        end
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        local interactionType = ...
        if Enum.PlayerInteractionType and interactionType == Enum.PlayerInteractionType.Auctioneer then
            InitAuctionHouseSession()
        end
    elseif event == "AUCTION_HOUSE_SHOW" then
        InitAuctionHouseSession()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ResetScanState()
        scanState.dbWarmQueue = {}
        scanState.dbWarmIndex = 1
        if AGS.UI and AGS.UI.RestoreExpandedHeight then
            AGS.UI:RestoreExpandedHeight()
        end
        for _, it in ipairs(AGS.RawResults) do
            it.readyAuctionID = nil
            it.readyBuyoutAmount = nil
        end
    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        if not AGS.IsFullScanning then return end
        local total = (C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems()) or 0
        if total <= 0 then return end
        if scanState.phase == SCAN_STATE_REPLICATE_WAIT then
            BeginReplicateProcess(total)
        elseif total > (scanState.replicateTotal or 0) then
            scanState.replicateTotal = total
            scanState.replicateExpectedTotal = math.max(scanState.replicateExpectedTotal or 0, total)
        end
    elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
        if AGS.IsScanning and scanState.phase == SCAN_STATE_PROCESSING and scanState.retryWaitUntil > 0 then
            scanState.retryWaitUntil = math.min(scanState.retryWaitUntil, GetTime() + 0.04)
        end
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        if not AGS.IsScanning then return end
        scanState.moreInFlight = false
        scanState.hasReceivedFirstPage = true
        QueueBrowseBatch(C_AuctionHouse.GetBrowseResults())
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        if not AGS.IsScanning then return end
        local addedResults = ...
        scanState.moreInFlight = false
        QueueBrowseBatch(addedResults)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local itemID = ...
        if itemID == PROBE_ITEM_ID and not suffixTableReady then
            BuildSuffixLookupTable()
        end
        if itemID and #scanState.pendingHyperlinkItems > 0 then
            for i = #scanState.pendingHyperlinkItems, 1, -1 do
                local item = scanState.pendingHyperlinkItems[i]
                if item and item.itemID == itemID and item.pendingHyperlink and not item.resolvedItemLink then
                    if ApplyResolvedItemLink(item, item.pendingHyperlink) then
                        table.remove(scanState.pendingHyperlinkItems, i)
                        OnItemResolved(item)
                    end
                end
            end
        end
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if AGS.IsScanning and scanState.phase == SCAN_STATE_THROTTLED then
            if scanState.pendingQuery then
                DispatchBrowseOrWait(scanState.pendingQuery)
            elseif scanState.pendingMore then
                DispatchBrowseOrWait(nil)
            end
        elseif AGS.IsScanning and scanState.phase == SCAN_STATE_PROCESSING and scanState.pendingMore and not scanState.moreInFlight then
            scanState.pendingMore = false
            TryPipelineMoreBrowseResults()
        elseif not AGS.IsScanning and (#scanState.resolveQueue > 0 or scanState.pendingResolveItem or #scanState.refreshQueue > 0 or scanState.pendingRefresh) then
            scanState.resolveWaitUntil = math.min(scanState.resolveWaitUntil, GetTime() + 0.05)
        end
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if AGS.IsScanning then
            if scanState.phase == SCAN_STATE_BROWSING then
                -- Re-queue dropped query/page when AH throttle clears
                scanState.moreInFlight = false
                scanState.phase = SCAN_STATE_THROTTLED
                if not scanState.hasReceivedFirstPage and scanState.lastQuery then
                    scanState.pendingQuery = scanState.lastQuery
                else
                    scanState.pendingMore = true
                end
                if AGS.UI then AGS.UI:SetStatus(L.STATUS_THROTTLE_RETRY or "AH throttled – retrying automatically...") end
            elseif scanState.phase == SCAN_STATE_PROCESSING and scanState.moreInFlight then
                scanState.moreInFlight = false
                scanState.pendingMore = true
            end
        else
            if scanState.pendingBuyItem then
                scanState.pendingBuyItem = nil
                scanState.buySentTime = 0
                if AGS.UI then AGS.UI:SetStatus(L.STATUS_THROTTLE_WAIT or "Waiting for AH throttle...") end
            end
            local dropped = scanState.pendingRefresh
            if dropped then
                scanState.pendingRefresh = nil
                dropped.retries = (dropped.retries or 0) + 1
                if dropped.retries <= 2 then
                    table.insert(scanState.refreshQueue, 1, dropped)
                else
                    scanState.refreshDone = (scanState.refreshDone or 0) + 1
                end
                scanState.resolveWaitUntil = GetTime() + 0.6
            end
            if scanState.pendingResolveItem then
                local dropped = scanState.pendingResolveItem
                scanState.pendingResolveItem = nil
                dropped._resolveRetries = (dropped._resolveRetries or 0) + 1
                if dropped._resolveRetries <= 2 then
                    dropped.inspectQueried = false
                    table.insert(scanState.resolveQueue, 1, dropped)
                else
                    dropped.inspectFailed = true
                end
                scanState.resolveWaitUntil = GetTime() + 0.6
            end
            if scanState.pendingInspectItem then
                local dropped = scanState.pendingInspectItem
                scanState.pendingInspectItem = nil
                scanState.inspectSentTime = 0
                dropped.inspectQueried = false
            end
        end
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if not AGS.IsScanning then return end
        ResetScanState()
        if AGS.UI then AGS.UI:SetStatus(L.STATUS_BROWSE_FAILED or "Auction House browse failed. Wait a moment and retry.") end
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        local auctionID = ...
        local purchase = scanState.activePurchase
        if purchase and (not auctionID or auctionID == purchase.auctionID) then
            scanState.activePurchase = nil
            if AGS.UI then
                AGS.UI:SetStatus(string.format(L.STATUS_PURCHASED or "Purchased %s for %s!", purchase.item.link or purchase.item.name, GetMoneyString(purchase.amount, true)))
            end
        end
    elseif event == "AUCTION_HOUSE_SHOW_ERROR" or event == "UI_ERROR_MESSAGE" then
        local purchase = scanState.activePurchase
        if purchase and (event == "AUCTION_HOUSE_SHOW_ERROR" or (GetTime() - purchase.time) < 2.0) then
            local errMsg = (event == "UI_ERROR_MESSAGE") and select(2, ...) or (...)
            scanState.activePurchase = nil
            local isSecret = _G["issecretvalue"]
            if isSecret and isSecret(errMsg) then errMsg = nil end
            if AGS.UI then
                if type(errMsg) == "string" and errMsg ~= "" then
                    AGS.UI:SetStatus(errMsg)
                else
                    AGS.UI:SetStatus(string.format(L.STATUS_BUYOUT_FAILED or "Buyout failed for %s.", purchase.item.link or purchase.item.name))
                end
            end
        end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        local itemKey = ...
        local pendingBuy = scanState.pendingBuyItem
        local pendingInspect = scanState.pendingInspectItem
        local pendingResolve = scanState.pendingResolveItem
        local pendingRefresh = scanState.pendingRefresh
        local buyMatches = pendingBuy and ItemKeysMatch(itemKey, pendingBuy.itemKey)
        local inspectMatches = pendingInspect and ItemKeysMatch(itemKey, pendingInspect.itemKey)
        local resolveMatches = pendingResolve and ItemKeysMatch(itemKey, pendingResolve.itemKey)
        local refreshMatches = pendingRefresh and ItemKeysMatch(itemKey, pendingRefresh.itemKey)

        if not (buyMatches or inspectMatches or resolveMatches or refreshMatches) then return end

        local collected = CollectAndReconcileSearchResults(itemKey)

        if refreshMatches then
            scanState.pendingRefresh = nil
            scanState.refreshDone = (scanState.refreshDone or 0) + 1
            scanState.resolveWaitUntil = GetTime() + 0.12
            local maxBuyout = AGS.Filters.maxBuyout or 0
            for i = #AGS.RawResults, 1, -1 do
                local item = AGS.RawResults[i]
                if item and ItemKeysMatch(item.itemKey, itemKey) then
                    item.readyAuctionID = nil
                    item.readyBuyoutAmount = nil
                    local isExact = (item.resolvedItemLink ~= nil)
                    local _, liveBuyout, matchCount = PickMatchingSearchResult(collected, item.resolvedItemLink or item.link, true, isExact)
                    if liveBuyout and liveBuyout.buyoutAmount and liveBuyout.buyoutAmount > 0 then
                        item.buyoutPrice = liveBuyout.buyoutAmount
                        if collected.isComplete and matchCount and matchCount > 0 then
                            item.totalQuantity = matchCount
                        end
                        if not item.resolvedItemLink and liveBuyout.itemLink and liveBuyout.itemLink ~= "" then
                            ApplyResolvedItemLink(item, liveBuyout.itemLink, true)
                        end
                        if maxBuyout > 0 and item.buyoutPrice > maxBuyout then
                            table.remove(AGS.RawResults, i)
                        end
                    elseif collected.isComplete then
                        table.remove(AGS.RawResults, i)
                    end
                end
            end
            AGS:RebuildResults()
            UpdateResolveStatus()
        end

        if resolveMatches then
            scanState.pendingResolveItem = nil
            scanState.resolveWaitUntil = GetTime() + 0.12
            ApplyLiveInspectResult(pendingResolve, collected)
            UpdateResolveStatus()
        end

        if inspectMatches then
            scanState.pendingInspectItem = nil
            scanState.inspectSentTime = 0
            ApplyLiveInspectResult(pendingInspect, collected)
        end

        if buyMatches then
            scanState.pendingBuyItem = nil
            scanState.buySentTime = 0
            local requireExactBuy = (pendingBuy.resolvedItemLink ~= nil) and true or false
            local firstInfo = PickMatchingSearchResult(collected, pendingBuy.resolvedItemLink or pendingBuy.link, true, requireExactBuy)
            if firstInfo and firstInfo.itemLink then
                if ApplyResolvedItemLink(pendingBuy, firstInfo.itemLink, true) then
                    OnItemResolved(pendingBuy)
                end
            end
            if firstInfo and firstInfo.auctionID and firstInfo.buyoutAmount and firstInfo.buyoutAmount > 0 then
                pendingBuy.readyAuctionID = firstInfo.auctionID
                pendingBuy.readyBuyoutAmount = firstInfo.buyoutAmount
                pendingBuy.buyoutPrice = firstInfo.buyoutAmount
                if AGS.UI then
                    AGS.UI:SetStatus(string.format(L.STATUS_READY_CONFIRM or "Cheapest listing ready (%s). Click 'Confirm Buy' to purchase %s.", GetMoneyString(firstInfo.buyoutAmount, true), pendingBuy.link or pendingBuy.name))
                    if AGS.UI.UpdateResults then AGS.UI:UpdateResults() end
                    if AGS.UI.RefreshTooltipForItem then AGS.UI:RefreshTooltipForItem(pendingBuy) end
                end
                return
            end
            if AGS.UI then
                AGS.UI:SetStatus(string.format(L.STATUS_NO_BUYOUT or "No active buyout listing found for %s.", pendingBuy.link or pendingBuy.name))
            end
        end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        ClearPawnUpgradeCache()
    elseif event == "PLAYER_LEVEL_UP" or event == "SKILL_LINES_CHANGED" then
        sessionUnusableCache = {}
        sessionSubTypeUnusable = {}
        ClearPawnUpgradeCache()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if AGS.UI and AGS.UI.OnCombatEnded then
            AGS.UI:OnCombatEnded()
        end
    end
end)
