local Addon = LibStub('AceAddon-3.0'):GetAddon('WoWthing_Collector')
local Module = Addon:NewModule('Achievements')


Module.db = {}

function Module:OnEnable()
    self:RegisterBucketEvent({ 'CRITERIA_UPDATE' }, 1, 'UpdateAchievements')
end

function Module:OnEnteringWorld()
    self:UpdateAchievements()
end

function Module:UpdateAchievements()
    WWTCSaved.scanTimes.achievements = time()
    Addon.charData.scanTimes.achievements = time()

    local accountAchievements = {}
    local charAchievements = {}

    for _, achievement in ipairs(self.db.achievements) do
        local achievementId, alwaysSaveCriteria = unpack(achievement)
        local criteria = {}
        local _, _, _, _, _, _, _, _, flags, _, _, _, earnedByCharacter = GetAchievementInfo(achievementId)

        -- This is nil if the achievement doesn't exist somehow
        if earnedByCharacter ~= nil then
            local isAccountWide = bit.band(flags, ACHIEVEMENT_FLAGS_ACCOUNT) == ACHIEVEMENT_FLAGS_ACCOUNT
            
            if alwaysSaveCriteria or not earnedByCharacter then
                local numCriteria = self.db.criteria[achievementId] or GetAchievementNumCriteria(achievementId)
                for i = 1, numCriteria do
                    -- offset by 1 due to pcall result
                    local success, _, _, _, quantity, _, characterName = pcall(GetAchievementCriteriaInfo, achievementId, i, true)
                    if success == false then
                        criteria = {}
                        break
                    end
                    
                    if isAccountWide then
                        table.insert(criteria, quantity)
                    else
                        -- characterName will be nil if the criteria is lying about being complete
                        table.insert(criteria, characterName == nil and 0 or quantity)
                    end
                end
            end

            table.insert(isAccountWide and accountAchievements or charAchievements, {
                id = achievementId,
                earned = earnedByCharacter,
                criteria = criteria,
            })
        end
    end

    WWTCSaved.achievements = accountAchievements
    Addon.charData.achievements = charAchievements
end
