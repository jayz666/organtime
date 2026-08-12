local organPrices = {}
for _, organ in ipairs(Config.Organs) do
    organPrices[organ.name] = organ.price
end

local inspections = {}
local pedOrgans = {}
local rateLimits = {}

local function throttled(source, key)
    local delay = Config.Security.callbackCooldown[key]
    if not delay then return false end
    local now = GetGameTimer()
    local player = rateLimits[source]
    if not player then
        player = {}
        rateLimits[source] = player
    end
    if player[key] and now - player[key] < delay then return true end
    player[key] = now
    return false
end

local function toVector3(coords)
    if type(coords) == 'vector3' then return coords end
    if type(coords) == 'table' then
        local x, y, z = coords.x or coords[1], coords.y or coords[2], coords.z or coords[3]
        if type(x) == 'number' and type(y) == 'number' and type(z) == 'number' then
            return vector3(x, y, z)
        end
    end
    return nil
end

local function getPlayerCoords(source)
    local ped = GetPlayerPed(source)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

local function isPlayerPed(entity)
    for _, playerId in ipairs(GetPlayers()) do
        if GetPlayerPed(playerId) == entity then return true end
    end
    return false
end

-- Resolves a client supplied network id and makes sure the player is actually
-- standing next to that ped. Returns nil when the client cannot be trusted.
local function resolveNearbyPed(source, netId)
    if type(netId) ~= 'number' or netId ~= netId or netId <= 0 then return nil end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) then return nil end
    if GetEntityType(entity) ~= 1 then return nil end
    if isPlayerPed(entity) then return nil end

    local playerCoords = getPlayerCoords(source)
    if not playerCoords then return nil end
    if #(playerCoords - GetEntityCoords(entity)) > Config.Security.maxInteractDistance then return nil end

    return entity
end

local function buildPedOrgans()
    local result = {}
    for _, organ in ipairs(Config.Organs) do
        if organ.rarity >= 1.0 or math.random() < organ.rarity then
            table.insert(result, organ)
        end
    end
    return result
end

local market = {}

local function findBuyerById(id)
    for _, buyer in ipairs(Config.Buyers) do
        if buyer.id == id then return buyer end
    end
    return nil
end

local function generateMarket()
    market = {}
    for _, buyer in ipairs(Config.Buyers) do
        local data = {
            multiplier = math.random(Config.Market.priceMultiplierMin * 100, Config.Market.priceMultiplierMax * 100) / 100,
            demands = {},
            rareRequest = nil,
            bloodType = nil,
        }

        for _, organ in ipairs(Config.Organs) do
            data.demands[organ.name] = math.random(Config.Market.demandMin, Config.Market.demandMax)
        end

        if math.random(1, 100) <= Config.Market.rareRequestChance then
            local request = Config.Organs[math.random(1, #Config.Organs)]
            data.rareRequest = request.name
        end

        if math.random(1, 100) <= Config.Market.bloodTypeChance then
            data.bloodType = Config.DonorInfo.bloodTypes[math.random(1, #Config.DonorInfo.bloodTypes)]
        end

        market[buyer.id] = data
    end
end

local function getMarketPrice(buyerId, organ)
    local data = market[buyerId]
    if not data then return 0 end

    local demand = data.demands[organ.name]
    if not demand or demand <= 0 then
        return Config.Market.noDemandPrice
    end

    local price = (organPrices[organ.name] or 0) * data.multiplier

    if data.rareRequest and data.rareRequest == organ.name then
        price = price * Config.Market.rareRequestBonus
    end

    if data.bloodType and organ.bloodType == data.bloodType then
        price = price * Config.Market.bloodTypeBonus
    end

    return price
end

local weaponGroupCache = {}

local function getWeaponGroup(hash)
    if not hash or hash == 0 then return nil end
    if weaponGroupCache[hash] then return weaponGroupCache[hash] end
    local ok, group = pcall(GetWeapontypeGroup, hash)
    if not ok then return nil end
    weaponGroupCache[hash] = group
    return group
end

local function isGunGroup(group)
    if not group then return false end
    for _, g in ipairs(Config.OrganQuality.weaponGroups.guns) do
        if group == g then return true end
    end
    return false
end

local function isExplosiveGroup(group)
    if not group then return false end
    for _, g in ipairs(Config.OrganQuality.weaponGroups.explosions) do
        if group == g then return true end
    end
    return false
end

local function calculateQuality(weaponHash)
    if not Config.OrganQuality.enabled then return 100 end

    local quality = math.random(Config.OrganQuality.baseMin, Config.OrganQuality.baseMax)

    if weaponHash and weaponHash ~= 0 then
        local group = getWeaponGroup(weaponHash)
        if isGunGroup(group) then
            quality = quality - math.random(Config.OrganQuality.gunshot.min, Config.OrganQuality.gunshot.max)
        elseif isExplosiveGroup(group) then
            quality = quality - math.random(Config.OrganQuality.explosion.min, Config.OrganQuality.explosion.max)
        end
    end

    if math.random(1, 100) <= Config.OrganQuality.extractionMistake.chance then
        quality = quality - math.random(Config.OrganQuality.extractionMistake.min, Config.OrganQuality.extractionMistake.max)
    end

    quality = quality - math.random(Config.OrganQuality.degradation.min, Config.OrganQuality.degradation.max)

    if quality > 100 then quality = 100 end
    if quality < 1 then quality = 1 end
    return quality
end

local function getCauseOfDeath(weaponHash)
    if not weaponHash or weaponHash == 0 then
        return Config.DonorInfo.causes.sedation
    end

    local group = getWeaponGroup(weaponHash)
    if isGunGroup(group) then
        return Config.DonorInfo.causes.gunshot
    elseif isExplosiveGroup(group) then
        return Config.DonorInfo.causes.explosion
    end

    return Config.DonorInfo.causes.melee
end

local function buildDonorInfo(weaponHash, quality)
    local now = os.time()
    return {
        quality = quality,
        bloodType = Config.DonorInfo.bloodTypes[math.random(1, #Config.DonorInfo.bloodTypes)],
        age = math.random(Config.DonorInfo.ageMin, Config.DonorInfo.ageMax),
        sex = Config.DonorInfo.sexes[math.random(1, #Config.DonorInfo.sexes)],
        causeOfDeath = getCauseOfDeath(weaponHash),
        harvestedAt = now,
        expiresAt = now + (Config.Preservation.spoilMinutes * 60),
        donorId = ('%s%s'):format(Config.DonorInfo.idPrefix, math.random(1000, 9999)),
    }
end

local function findCooler(source)
    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return nil end
    for _, slot in pairs(slots) do
        local organs = slot.metadata and slot.metadata.organs or {}
        if #organs < Config.MaxCoolerStorage then
            return slot
        end
    end
    -- return first even if full
    return slots[1]
end

local function updateCoolerSlot(source, slot)
    local metadata = slot.metadata or {}
    local organs = metadata.organs or {}
    if #organs == 0 then
        metadata.lastUpdate = os.time()
        if not metadata.coolantUntil then metadata.coolantUntil = 0 end
        exports.ox_inventory:SetMetadata(source, slot.slot, metadata)
        return metadata
    end

    local now = os.time()
    local last = metadata.lastUpdate or now
    local elapsed = math.max(0, now - last)
    local refrigerated = (metadata.coolantUntil or 0) > now
    local rate = Config.Preservation.qualityLossPerMinute
    if refrigerated then
        rate = rate * Config.Preservation.refrigeratedLossFactor
    end
    local totalLoss = (elapsed / 60) * rate

    for i, organ in ipairs(organs) do
        local life = now - organ.harvestedAt
        if life > Config.Preservation.spoilMinutes * 60 then
            organ.quality = Config.Preservation.spoilQuality
            organ.spoiled = true
        else
            organ.quality = math.max(Config.Preservation.spoilQuality, (organ.quality or 100) - totalLoss)
            if organ.quality <= Config.Preservation.spoilQuality then
                organ.quality = Config.Preservation.spoilQuality
                organ.spoiled = true
            end
        end
    end

    metadata.lastUpdate = now
    if not metadata.coolantUntil then metadata.coolantUntil = 0 end
    exports.ox_inventory:SetMetadata(source, slot.slot, metadata)
    return metadata
end

local function generateSerial()
    return ('COOL%s'):format(math.random(100000, 999999))
end

generateMarket()

local playerRisk = {}
local lastAlert = {}
local evidence = {}

local function getPoliceSources()
    local targets = {}
    for _, playerId in ipairs(GetPlayers()) do
        local ok, player = pcall(function() return exports.qbx_core:GetPlayer(tonumber(playerId)) end)
        local job = ok and player and player.PlayerData and player.PlayerData.job
        if job then
            for _, name in ipairs(Config.Security.policeJobs) do
                if job.name == name and job.onduty ~= false then
                    targets[#targets + 1] = tonumber(playerId)
                    break
                end
            end
        end
    end
    return targets
end

local function triggerPoliceAlert(source, coords, action)
    local message = ('Organ harvesting %s reported'):format(action)
    if Config.Crime.dispatch == 'custom' then
        for _, playerId in ipairs(getPoliceSources()) do
            TriggerClientEvent(Config.Crime.dispatchEvent, playerId, source, coords, message)
        end
    elseif Config.Crime.dispatch == 'qbx_police' then
        pcall(function()
            exports.qbx_police:SendDispatch(coords, message)
        end)
    end
end

local function scheduleBodyDiscovery(source, coords)
    if not Config.Crime.bodyDiscovery or not Config.Crime.bodyDiscovery.enabled then return end
    SetTimeout(Config.Crime.bodyDiscovery.delay * 1000, function()
        if math.random(1, 100) <= Config.Crime.bodyDiscovery.chance then
            triggerPoliceAlert(source, coords, 'body discovered')
        end
    end)
end

local function isInCctvRange(coords)
    local cctv = Config.Crime.cctv
    if not cctv or not cctv.enabled then return false end
    for _, camera in ipairs(cctv.cameras) do
        if #(coords - camera) < cctv.range then return true end
    end
    return false
end

lib.callback.register('custom_organ_harvest:crimeCheck', function(source, action, coords, extras)
    if not Config.Crime.enabled then return false end
    if type(action) ~= 'string' or not Config.Crime.actionChance[action] then return false end
    if throttled(source, 'crimeCheck') then return false end

    -- The scene of the crime is always taken from the server side player position
    -- so a client cannot spoof alerts or evidence at arbitrary coordinates.
    local playerCoords = getPlayerCoords(source)
    if not playerCoords then return false end
    local clientCoords = toVector3(coords)
    if clientCoords and #(playerCoords - clientCoords) <= Config.Security.maxInteractDistance then
        coords = clientCoords
    else
        coords = playerCoords
    end

    local now = os.time()
    if (lastAlert[source] or 0) + Config.Crime.policeAlertCooldown > now then return false end

    local base = Config.Crime.actionChance[action] or 0
    local witnesses = tonumber(extras and extras.witnesses) or 0
    if witnesses ~= witnesses or witnesses < 0 then witnesses = 0 end
    witnesses = math.min(math.floor(witnesses), Config.Security.maxWitnesses)
    local cctv = isInCctvRange(coords)
    local risk = playerRisk[source] or 0

    local chance = base + (witnesses * Config.Crime.witnessMultiplier)
    if cctv then chance = chance + Config.Crime.cctvMultiplier end
    chance = chance + risk
    chance = math.min(100, chance)

    if Config.Crime.blood and Config.Crime.blood.enabled and math.random(1, 100) <= Config.Crime.blood.chance then
        evidence[source] = evidence[source] or {}
        table.insert(evidence[source], { type = 'blood', coords = coords, timestamp = now })
        TriggerClientEvent('custom_organ_harvest:client:spawnEvidence', -1, coords, 'blood')
    end

    if Config.Crime.fingerprints and Config.Crime.fingerprints.enabled and math.random(1, 100) <= Config.Crime.fingerprints.chance then
        evidence[source] = evidence[source] or {}
        table.insert(evidence[source], { type = 'fingerprint', coords = coords, timestamp = now, source = source })
    end

    if action == 'sedate' and Config.Crime.bodyDiscovery and Config.Crime.bodyDiscovery.enabled then
        scheduleBodyDiscovery(source, coords)
    end

    if math.random(1, 100) <= chance then
        lastAlert[source] = now
        playerRisk[source] = 0
        triggerPoliceAlert(source, coords, action)
        return true
    end

    playerRisk[source] = math.min(Config.Crime.maxRisk, risk + Config.Crime.riskIncrease)
    return false
end)

local activeContracts = {}
local reputation = {}
local lastContractRequest = {}

local function generateContract(source)
    if not Config.Contracts.enabled then return nil end
    local contracts = activeContracts[source] or {}

    local now = os.time()
    for i = #contracts, 1, -1 do
        if contracts[i].expiresAt < now then
            table.remove(contracts, i)
        end
    end

    if #contracts >= Config.Contracts.maxActive then return nil end

    local organ = Config.Organs[math.random(1, #Config.Organs)]
    local bloodType = Config.DonorInfo.bloodTypes[math.random(1, #Config.DonorInfo.bloodTypes)]
    local minQuality = math.random(70, 95)
    local maxAge = math.random(25, 65)
    local difficulty = 1
    if minQuality >= 90 then difficulty = difficulty + 1 end
    if maxAge <= 40 then difficulty = difficulty + 1 end
    if bloodType:match('%-$') then difficulty = difficulty + 1 end

    local base = organ.price * Config.Contracts.payoutMultiplier
    local multiplier = bloodType:match('%-$') and Config.Contracts.negativeRhMultiplier or Config.Contracts.bloodTypeMultiplier
    local payout = math.floor(base * difficulty * multiplier)
    local rep = math.floor(Config.Contracts.baseReputation * difficulty)

    local contract = {
        id = ('CNT%s'):format(math.random(100000, 999999)),
        organName = organ.name,
        organLabel = organ.label,
        bloodType = bloodType,
        minQuality = minQuality,
        maxAge = maxAge,
        difficulty = difficulty,
        payout = payout,
        reputation = rep,
        expiresAt = now + Config.Contracts.timeLimit,
    }

    table.insert(contracts, contract)
    activeContracts[source] = contracts
    return contract
end

lib.callback.register('custom_organ_harvest:requestContract', function(source)
    if not Config.Contracts.enabled then return nil end
    if throttled(source, 'contract') then return nil end
    local now = os.time()
    if (lastContractRequest[source] or 0) + Config.Contracts.requestCooldown > now then return nil end
    lastContractRequest[source] = now
    return generateContract(source)
end)

lib.callback.register('custom_organ_harvest:getContracts', function(source)
    local contracts = activeContracts[source] or {}
    local now = os.time()
    for i = #contracts, 1, -1 do
        if contracts[i].expiresAt < now then
            table.remove(contracts, i)
        end
    end
    return contracts
end)

lib.callback.register('custom_organ_harvest:completeContract', function(source, contractId)
    if type(contractId) ~= 'string' then return false end
    if throttled(source, 'contractComplete') then return false end
    local contracts = activeContracts[source] or {}
    local index = nil
    for i, c in ipairs(contracts) do
        if c.id == contractId then index = i; break end
    end
    if not index then return false end
    local contract = contracts[index]
    if contract.expiresAt < os.time() then
        table.remove(contracts, index)
        return false
    end

    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return false end

    local slot = slots[1]
    local metadata = updateCoolerSlot(source, slot)
    local organs = metadata.organs or {}

    for i, organ in ipairs(organs) do
        if organ.name == contract.organName
           and not organ.spoiled
           and (organ.quality or 0) >= contract.minQuality
           and organ.age <= contract.maxAge
           and organ.bloodType == contract.bloodType
        then
            table.remove(organs, i)
            metadata.organs = organs
            metadata.lastUpdate = os.time()
            metadata.coolantUntil = metadata.coolantUntil or 0
            exports.ox_inventory:SetMetadata(source, slot.slot, metadata)

            table.remove(contracts, index)
            reputation[source] = (reputation[source] or 0) + contract.reputation
            exports.qbx_core:AddMoney(source, 'cash', contract.payout, 'Organ contract')
            return true
        end
    end
    return false
end)

lib.callback.register('custom_organ_harvest:sedatePed', function(source, netId)
    if throttled(source, 'sedate') then return false end
    if not resolveNearbyPed(source, netId) then return false end

    if not pedOrgans[netId] then
        local removed = exports.ox_inventory:RemoveItem(source, Config.Items.magicDust, 1)
        if not removed then return false end
        pedOrgans[netId] = buildPedOrgans()
    end
    return true
end)

lib.callback.register('custom_organ_harvest:inspectPed', function(source, netId)
    if throttled(source, 'inspect') then return false end
    if not resolveNearbyPed(source, netId) then return false end

    local hasScalpel = exports.ox_inventory:Search(source, 'count', Config.Items.scalpel) > 0
    if not hasScalpel then return false end

    if Config.MedicalEquipment.inspect.requireScanner then
        local hasScanner = exports.ox_inventory:Search(source, 'count', Config.MedicalEquipment.portableScanner) > 0
        if not hasScanner then return false end
    end

    local organs = pedOrgans[netId]
    if not organs or #organs == 0 then
        pedOrgans[netId] = nil
        return false
    end

    local removed = exports.ox_inventory:RemoveItem(source, Config.Items.scalpel, 1)
    if not removed then return false end

    local index = math.random(1, #organs)
    local organ = organs[index]
    inspections[source] = { organ = organ, netId = netId, index = index }
    return organ
end)

lib.callback.register('custom_organ_harvest:extractOrgan', function(source, netId, weaponHash)
    if throttled(source, 'extract') then return false end

    local ped = resolveNearbyPed(source, netId)
    if not ped then return false end

    weaponHash = tonumber(weaponHash) or 0

    local hasBonesaw = exports.ox_inventory:Search(source, 'count', Config.Items.bonesaw) > 0
    if not hasBonesaw then return false end

    if Config.MedicalEquipment.extract.requireSurgicalKit then
        local hasSurgicalKit = exports.ox_inventory:Search(source, 'count', Config.MedicalEquipment.surgicalKit) > 0
        if not hasSurgicalKit then return false end
    end

    local data = inspections[source]
    if not data or data.netId ~= netId then return false end

    local organs = pedOrgans[netId]
    if not organs then
        inspections[source] = nil
        return false
    end

    local found = nil
    for i, o in ipairs(organs) do
        if o.name == data.organ.name then
            found = i
            break
        end
    end
    if not found then
        inspections[source] = nil
        return false
    end

    local removedBonesaw = exports.ox_inventory:RemoveItem(source, Config.Items.bonesaw, 1)
    if not removedBonesaw then return false end

    if Config.MedicalEquipment.extract.requireSurgicalKit and Config.MedicalEquipment.extract.consumeSurgicalKit then
        exports.ox_inventory:RemoveItem(source, Config.MedicalEquipment.surgicalKit, 1)
    end

    local hasPreservation = exports.ox_inventory:Search(source, 'count', Config.MedicalEquipment.preservationSolution) > 0
    local usePreservation = hasPreservation and Config.MedicalEquipment.extract.consumePreservation
    if usePreservation then
        exports.ox_inventory:RemoveItem(source, Config.MedicalEquipment.preservationSolution, 1)
    end

    local organ = table.remove(organs, found)
    if #organs == 0 then
        pedOrgans[netId] = nil
    end
    inspections[source] = nil

    local quality = calculateQuality(weaponHash)

    if Config.MedicalEquipment.extract.requireSurgicalKit then
        quality = quality + (Config.MedicalEquipment.extract.qualityBonus.surgicalKit or 0)
    end

    if usePreservation then
        quality = quality + (Config.MedicalEquipment.extract.qualityBonus.preservationSolution or 0)
    end

    local damaged = false
    if math.random(1, 100) <= Config.MedicalEquipment.extract.failChance then
        damaged = true
        quality = quality - math.random(Config.MedicalEquipment.extract.failDamage.min, Config.MedicalEquipment.extract.failDamage.max)
    end

    if quality > 100 then quality = 100 end
    if quality < 1 then quality = 1 end

    local donor = buildDonorInfo(weaponHash, quality)
    donor.name = organ.name
    donor.label = organ.label
    donor.damaged = damaged

    local slot = findCooler(source)
    if not slot then return false end

    local metadata = slot.metadata or {}
    local coolerOrgans = metadata.organs or {}
    if #coolerOrgans >= Config.MaxCoolerStorage then return false end

    table.insert(coolerOrgans, donor)
    metadata.BoxSerial = metadata.BoxSerial or generateSerial()
    metadata.organs = coolerOrgans
    metadata.lastUpdate = os.time()
    metadata.coolantUntil = metadata.coolantUntil or 0
    exports.ox_inventory:SetMetadata(source, slot.slot, metadata)

    return donor
end)

lib.callback.register('custom_organ_harvest:sellOrgans', function(source, buyerId)
    if type(buyerId) ~= 'string' then return nil end
    if throttled(source, 'sell') then return nil end

    local buyer = findBuyerById(buyerId)
    if not buyer then return nil end

    local playerCoords = getPlayerCoords(source)
    if not playerCoords then return nil end
    if #(playerCoords - buyer.coords) > Config.Security.maxInteractDistance then return nil end

    local data = market[buyerId]
    if not data then return nil end

    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return nil end

    local slot = slots[1]
    local metadata = updateCoolerSlot(source, slot)
    local organs = metadata.organs or {}

    if #organs == 0 then return 0 end

    local total = 0
    for i, organ in ipairs(organs) do
        if not organ.spoiled then
            local price = getMarketPrice(buyerId, organ)
            if price > 0 then
                local quality = organ.quality or 100
                total = total + (price * (quality / 100))
                data.demands[organ.name] = math.max(0, (data.demands[organ.name] or 0) - 1)
            end
        end
    end

    total = math.max(0, math.floor(total))

    metadata.organs = {}
    metadata.lastUpdate = os.time()
    metadata.coolantUntil = metadata.coolantUntil or 0
    exports.ox_inventory:SetMetadata(source, slot.slot, metadata)

    if total > 0 then
        exports.qbx_core:AddMoney(source, 'cash', total, ('Organ sale to %s'):format(buyer.id))
    end

    return total
end)

lib.callback.register('custom_organ_harvest:getMarketInfo', function(source, buyerId)
    if type(buyerId) ~= 'string' then return nil end
    local buyer = findBuyerById(buyerId)
    if not buyer then return nil end

    local data = market[buyerId]
    if not data then return nil end

    local organNames = {}
    for _, organ in ipairs(Config.Organs) do
        organNames[organ.name] = organ.label
    end

    local demands = {}
    for name, count in pairs(data.demands) do
        table.insert(demands, { name = name, label = organNames[name] or name, count = count })
    end

    return {
        label = buyer.label,
        multiplier = data.multiplier,
        rareRequest = data.rareRequest,
        rareRequestLabel = data.rareRequest and organNames[data.rareRequest],
        rareRequestBonus = Config.Market.rareRequestBonus,
        bloodType = data.bloodType,
        bloodTypeBonus = Config.Market.bloodTypeBonus,
        demands = demands,
    }
end)

lib.callback.register('custom_organ_harvest:useHackZero', function(source)
    if throttled(source, 'hackZero') then return false end
    local removed = exports.ox_inventory:RemoveItem(source, Config.Items.hackZero, 1)
    if not removed then return false end

    exports.qbx_core:AddMoney(source, 'cash', 500, 'Hack zero reward')
    return true
end)

lib.callback.register('custom_organ_harvest:getCoolerInfo', function(source)
    if throttled(source, 'cooler') then return false end
    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return false end

    local slot = slots[1]
    local metadata = updateCoolerSlot(source, slot)
    return { organs = metadata.organs or {}, coolantUntil = metadata.coolantUntil or 0, lastUpdate = metadata.lastUpdate or os.time() }
end)

lib.callback.register('custom_organ_harvest:refillCoolant', function(source)
    if throttled(source, 'coolant') then return false end
    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return false end

    local removed = exports.ox_inventory:RemoveItem(source, Config.Preservation.coolantItem, 1)
    if not removed then return false end

    local slot = slots[1]
    local metadata = slot.metadata or {}
    local now = os.time()
    local current = metadata.coolantUntil or now
    if current < now then current = now end
    metadata.coolantUntil = math.min(current + (Config.Preservation.coolantMinutes * 60), now + (Config.Preservation.coolantMaxStack * 60))
    metadata.lastUpdate = now
    exports.ox_inventory:SetMetadata(source, slot.slot, metadata)
    return true
end)

AddEventHandler('playerDropped', function()
    local src = source
    inspections[src] = nil
    playerRisk[src] = nil
    lastAlert[src] = nil
    evidence[src] = nil
    activeContracts[src] = nil
    lastContractRequest[src] = nil
    reputation[src] = nil
    rateLimits[src] = nil
end)
