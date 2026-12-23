local Addon = LibStub('AceAddon-3.0'):GetAddon('WoWthing_Collector')
local Module = Addon:NewModule('WorldQuests')


Module.db = {}

local CAPI_GetAreaPOIForMap = C_AreaPoiInfo.GetAreaPOIForMap
local CAPI_GetAreaPOIInfo = C_AreaPoiInfo.GetAreaPOIInfo
local CAPI_GetAreaPOISecondsLeft = C_AreaPoiInfo.GetAreaPOISecondsLeft
local CAPI_GetEventsForMap = C_AreaPoiInfo.GetEventsForMap
local CDAT_GetSecondsUntilWeeklyReset = C_DateAndTime.GetSecondsUntilWeeklyReset
local CQIS_GetQuestClassification = C_QuestInfoSystem.GetQuestClassification
local CQL_GetQuestRewardCurrencies = C_QuestLog.GetQuestRewardCurrencies
local CTQ_GetQuestTimeLeftSeconds = C_TaskQuest.GetQuestTimeLeftSeconds
local CTQ_GetQuestsOnMap = C_TaskQuest.GetQuestsOnMap
local CUIWM_GetAllWidgetsBySetID = C_UIWidgetManager.GetAllWidgetsBySetID
local CUIWM_GetItemDisplayVisualizationInfo = C_UIWidgetManager.GetItemDisplayVisualizationInfo

local PROCESS_INTERVAL = 0.05
local SCAN_INTERVAL = 3--00
local QUEST_CHUNK_SIZE = 1

local REWARD_TYPE_CURRENCY = 11
local REWARD_TYPE_ITEM = 9


function Module:OnEnable()
    Addon.charData.worldQuests = Addon.charData.worldQuests or {}

    self.paused = false
    self.processing = false
    self.ticker = nil
    self.questMaps = {}
    self.queuedPois = {}
    self.queuedQuests = {}
    self.queuedZones = {}
    self.zoneIdToExpansionId = {}

    self:RegisterEvent('GOSSIP_SHOW', 'PauseProcessing')
    self:RegisterEvent('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', 'ResumeProcessing')
    self:RegisterEvent('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', 'PauseProcessing')
    self:RegisterEvent('QUEST_DETAIL', 'PauseProcessing')
    self:RegisterBucketEvent({ 'QUEST_LOG_UPDATE' }, 5, 'UpdateWorldQuests')
end

function Module:OnEnteringWorld()
    C_Timer.After(5, function() self:UpdateWorldQuests() end)
end

function Module:PauseProcessing()
    self.paused = true
end

function Module:ResumeProcessing()
    self.paused = false
end

function Module:UpdateWorldQuests()
    if self.processing then return end

    local now = time()
    if Addon.charData.scanTimes['worldQuests'] and (now - Addon.charData.scanTimes['worldQuests']) < SCAN_INTERVAL then
        return
    end

    Addon.charData.scanTimes['worldQuests'] = now

    wipe(self.queuedPois)
    wipe(self.queuedQuests)
    wipe(self.queuedZones)

    for _, expansion in pairs(self.db.expansions) do
        if Addon.charData.level >= expansion.minimumLevel then
            Addon.charData.worldQuests[expansion.id] = Addon.charData.worldQuests[expansion.id] or {}
            
            for _, zoneId in ipairs(expansion.zones) do
                Addon.charData.worldQuests[expansion.id][zoneId] = Addon.charData.worldQuests[expansion.id][zoneId] or {}
                self.zoneIdToExpansionId[zoneId] = expansion.id
                tinsert(self.queuedZones, zoneId)
            end
        end
    end

    self:BeginProcessing()
end

function Module:BeginProcessing()
    if self.processing then return end

    self.processing = true
    self.ticker = C_Timer.NewTicker(PROCESS_INTERVAL, function() self:ProcessQueue() end)
end

function Module:ProcessQueue()
    if self.paused then return end

    -- print('queue: '..#self.queuedZones..' zones, '..#self.queuedQuests..' quests')

    local zoneId = tremove(self.queuedZones)
    if zoneId ~= nil then
        self:ProcessZone(zoneId)
        return
    end

    local processedQuests = false
    for i = 1, QUEST_CHUNK_SIZE do
        local quest = tremove(self.queuedQuests)
        if quest == nil then break end
        
        processedQuests = true
        self:ProcessQuest(quest)
    end
    if processedQuests then return end

    local processedPois = false
    for i = 1, #self.queuedQuests do
        -- zoneId, poiId
        local poi = tremove(self.queuedPois)
        if poi == nil then break end

        processedPois = true
        self:ProcessPoi(poi[1], poi[2])
    end
    if processedPois then return end

    -- save any quests now
    for expansionIdZoneId, questMap in pairs(self.questMaps) do
        local expansionId, zoneId = strsplit('|', expansionIdZoneId)
        local zoneQuests = {}

        for _, quest in pairs(questMap) do
            tinsert(zoneQuests, quest)
        end

        Addon.charData.worldQuests[tonumber(expansionId)][tonumber(zoneId)] = zoneQuests
    end

    -- clean up any empty zones
    -- for _, zones in pairs(Addon.charData.worldQuests) do
    --     for zoneId, zoneQuests in pairs(zones) do
    --         if #zoneQuests == 0 then
    --             zones[zoneId][0] = ''
    --         end
    --     end
    -- end

    self.ticker:Cancel()
    self.ticker = nil
    self.processing = false
end

function Module:ProcessZone(zoneId)
    local now = time()
    
    local expansionId = self.zoneIdToExpansionId[zoneId]

    -- remove any expired quests
    local mapsKey = expansionId..'|'..zoneId
    self.questMaps[mapsKey] = {}
    local questMap = self.questMaps[mapsKey]
    for _, quest in ipairs(Addon.charData.worldQuests[expansionId][zoneId]) do
        local questId, expires = strsplit(':', quest)
        if tonumber(expires) > now then
            questMap[questId] = quest
        end
    end

    local quests = CTQ_GetQuestsOnMap(zoneId)
    if quests ~= nil then
        for _, quest in pairs(quests) do
            if quest.mapID == zoneId then
                tinsert(self.queuedQuests, quest)
            end
        end
    end

    local poiIds = CAPI_GetAreaPOIForMap(zoneId)
    if poiIds ~= nil then
        for _, poiId in ipairs(poiIds) do
            tinsert(self.queuedPois, { zoneId, poiId })
        end
    end

    local eventPoiIds = CAPI_GetEventsForMap(zoneId)
    if eventPoiIds ~= nil then
        for _, poiId in ipairs(eventPoiIds) do
            tinsert(self.queuedPois, { zoneId, poiId })
        end
    end
end

function Module:ProcessQuest(quest)
    local questId = quest.questID

    local timeRemaining = CTQ_GetQuestTimeLeftSeconds(questId)
    if timeRemaining == nil or timeRemaining <= 0 then return end

    WWTCSaved.worldQuestIds[questId] = true

    local rewardCurrencies = CQL_GetQuestRewardCurrencies(questId)
    local rewardItemCount = GetNumQuestLogRewards(questId)
    local rewardMoney = GetQuestLogRewardMoney(questId)

    if #rewardCurrencies == 0 and rewardItemCount == 0 and rewardMoney == 0 then return end

    local expires = Addon:RoundToNearest(time() + timeRemaining, 1800)
    local rewards = {}

    for _, currencyInfo in ipairs(rewardCurrencies) do
        tinsert(rewards, table.concat({
            REWARD_TYPE_CURRENCY,
            currencyInfo.currencyID,
            currencyInfo.totalRewardAmount,
        }, '-'))
    end

    for i = 1, rewardItemCount do
        local _, _, quantity, _, _, itemId, _ = GetQuestLogRewardInfo(i, questId)
        tinsert(rewards, table.concat({
            REWARD_TYPE_ITEM,
            itemId,
            quantity,
        }, '-'))
    end

    if rewardMoney > 0 then
        tinsert(rewards, table.concat({
            REWARD_TYPE_CURRENCY,
            0,
            rewardMoney
        }, '-'))
    end

    local zoneId = quest.mapID
    local expansionId = self.zoneIdToExpansionId[zoneId]

    self.questMaps[expansionId..'|'..zoneId][questId] = table.concat({
        questId,
        expires,
        string.format('%.1f', quest.x * 100),
        string.format('%.1f', quest.y * 100),
        table.concat(rewards, '|')
    }, ':')
end

function Module:ProcessPoi(zoneId, poiId)
    local questId = self.db.poiToQuest[poiId]
    if questId == nil then return end

    local poiInfo = CAPI_GetAreaPOIInfo(zoneId, poiId)
    if poiInfo == nil then return end

    -- Special Assignment POIs don't use POI time left, cool cool
    local secondsLeft = CAPI_GetAreaPOISecondsLeft(poiId) or CTQ_GetQuestTimeLeftSeconds(questId)
    if secondsLeft == nil then return end

    -- rewards are annoying
    local rewards = {}
    local widgetInfos = CUIWM_GetAllWidgetsBySetID(poiInfo.tooltipWidgetSet)
    for _, widgetInfo in ipairs(widgetInfos) do
        if widgetInfo.widgetType == Enum.UIWidgetVisualizationType.ItemDisplay then
            local visInfo = CUIWM_GetItemDisplayVisualizationInfo(widgetInfo.widgetID)
            if visInfo ~= nil then
                tinsert(rewards, table.concat({
                    9, -- Item
                    visInfo.itemInfo.itemID,
                    1,
                }, '-'))
            end
        end
    end

    local expansionId = self.zoneIdToExpansionId[zoneId]
    local expires = Addon:RoundToNearest(time() + secondsLeft, 1800)

    self.questMaps[expansionId..'|'..zoneId][questId] = table.concat({
        questId,
        expires,
        string.format('%.1f', poiInfo.position.x * 100),
        string.format('%.1f', poiInfo.position.y * 100),
        table.concat(rewards, '|')
    }, ':')
end
