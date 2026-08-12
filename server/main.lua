local resourceName = GetCurrentResourceName()

local function logError(context, err)
    print(('[%s] [ERROR] %s: %s'):format(resourceName, context, tostring(err)))
end

local function logWarn(context, message)
    print(('[%s] [WARN] %s: %s'):format(resourceName, context, message))
end

--- Calls fn through pcall, logging and swallowing nothing silently.
--- Returns ok, result so callers can decide how to propagate the failure.
local function protectedCall(context, fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then
        logError(context, result)
        return false, nil
    end
    return true, result
end

local function inventorySearch(source, kind, item)
    local ok, result = protectedCall(('ox_inventory:Search(%s, %s)'):format(kind, tostring(item)), function()
        return exports.ox_inventory:Search(source, kind, item)
    end)
    if not ok then return nil end
    return result
end

local function inventoryCount(source, item)
    local count = inventorySearch(source, 'count', item)
    if type(count) ~= 'number' then return nil end
    return count
end

local function inventoryRemove(source, item, count)
    local ok, result = protectedCall(('ox_inventory:RemoveItem(%s)'):format(tostring(item)), function()
        return exports.ox_inventory:RemoveItem(source, item, count or 1)
    end)
    if not ok then return nil end
    return result
end

local function inventorySetMetadata(source, slot, metadata)
    local ok = protectedCall(('ox_inventory:SetMetadata(slot %s)'):format(tostring(slot)), function()
        exports.ox_inventory:SetMetadata(source, slot, metadata)
    end)
    return ok
end

local function addMoney(source, amount, reason)
    local value = math.floor((amount or 0) + 0.5)
    if value <= 0 then return true end
    local ok = protectedCall(('qbx_core:AddMoney(%s)'):format(reason), function()
        exports.qbx_core:AddMoney(source, 'cash', value, reason)
    end)
    return ok, value
end

local function failure(code)
    return { success = false, error = code }
end

local organPrices = {}
for _, organ in ipairs(Config.Organs) do
    organPrices[organ.name] = organ.price
end

local inspections = {}
local pedOrgans = {}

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
            multiplier = math.random(math.floor(Config.Market.priceMultiplierMin * 100), math.floor(Config.Market.priceMultiplierMax * 100)) / 100,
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
    local ok, group = protectedCall(('GetWeapontypeGroup(%s)'):format(tostring(hash)), GetWeapontypeGroup, hash)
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

--- Returns a cooler slot with free space, or nil plus an error code.
local function findCooler(source)
    local slots = inventorySearch(source, 'slots', Config.Items.cooler)
    if not slots then return nil, 'inventory_error' end
    if #slots == 0 then return nil, 'no_cooler' end

    for _, slot in pairs(slots) do
        local organs = slot.metadata and slot.metadata.organs or {}
        if #organs < Config.MaxCoolerStorage then
            return slot
        end
    end

    return nil, 'cooler_full'
end

local function findAnyCooler(source)
    local slots = inventorySearch(source, 'slots', Config.Items.cooler)
    if not slots then return nil, 'inventory_error' end
    if #slots == 0 then return nil, 'no_cooler' end
    return slots[1]
end

local function updateCoolerSlot(source, slot)
    local metadata = slot.metadata or {}
    local organs = metadata.organs or {}
    if #organs == 0 then
        metadata.lastUpdate = os.time()
        if not metadata.coolantUntil then metadata.coolantUntil = 0 end
        if not inventorySetMetadata(source, slot.slot, metadata) then return nil end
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

    for _, organ in ipairs(organs) do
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
    if not inventorySetMetadata(source, slot.slot, metadata) then return nil end
    return metadata
end

local function generateSerial()
    return ('COOL%s'):format(math.random(100000, 999999))
end

generateMarket()

local playerRisk = {}
local lastAlert = {}
local evidence = {}

local function triggerPoliceAlert(source, coords, action)
    local message = ('Organ harvesting %s reported'):format(action)
    local dispatch = Config.Crime.dispatch

    if dispatch == 'custom' then
        TriggerClientEvent(Config.Crime.dispatchEvent, -1, source, coords, message)
    elseif dispatch == 'qbx_police' then
        local ok = protectedCall('qbx_police:SendDispatch', function()
            exports.qbx_police:SendDispatch(coords, message)
        end)
        if not ok then
            logWarn('triggerPoliceAlert', ('dispatch to qbx_police failed, alert lost: %s'):format(message))
        end
    elseif dispatch == 'none' then
        print(('[%s] %s at %s'):format(resourceName, message, tostring(coords)))
    else
        logWarn('triggerPoliceAlert', ('unknown Config.Crime.dispatch value "%s", no alert sent'):format(tostring(dispatch)))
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

lib.callback.register('custom_organ_harvest:crimeCheck', function(source, action, coords, extras)
    if not Config.Crime.enabled then return false end
    if not action or not coords then return false end

    local now = os.time()
    if (lastAlert[source] or 0) + Config.Crime.policeAlertCooldown > now then return false end

    local base = Config.Crime.actionChance[action] or 0
    local witnesses = extras and extras.witnesses or 0
    local cctv = extras and extras.cctv or false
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

local function pruneContracts(source)
    local contracts = activeContracts[source] or {}
    local now = os.time()
    for i = #contracts, 1, -1 do
        if contracts[i].expiresAt < now then
            table.remove(contracts, i)
        end
    end
    activeContracts[source] = contracts
    return contracts
end

--- Returns a contract, or nil plus an error code.
local function generateContract(source)
    if not Config.Contracts.enabled then return nil, 'disabled' end

    local contracts = pruneContracts(source)
    if #contracts >= Config.Contracts.maxActive then return nil, 'max_active' end

    local now = os.time()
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
    if not Config.Contracts.enabled then return failure('disabled') end

    local now = os.time()
    if (lastContractRequest[source] or 0) + Config.Contracts.requestCooldown > now then
        return failure('cooldown')
    end

    local contract, err = generateContract(source)
    if not contract then return failure(err or 'unknown') end

    lastContractRequest[source] = now
    return { success = true, contract = contract }
end)

lib.callback.register('custom_organ_harvest:getContracts', function(source)
    return pruneContracts(source)
end)

lib.callback.register('custom_organ_harvest:completeContract', function(source, contractId)
    if type(contractId) ~= 'string' then return failure('unknown_contract') end

    local contracts = pruneContracts(source)
    local index
    for i, c in ipairs(contracts) do
        if c.id == contractId then index = i; break end
    end
    if not index then return failure('unknown_contract') end

    local contract = contracts[index]
    if contract.expiresAt < os.time() then
        table.remove(contracts, index)
        return failure('expired')
    end

    local slot, err = findAnyCooler(source)
    if not slot then return failure(err) end

    local metadata = updateCoolerSlot(source, slot)
    if not metadata then return failure('inventory_error') end
    local organs = metadata.organs or {}

    for i, organ in ipairs(organs) do
        if organ.name == contract.organName
           and (organ.quality or 0) >= contract.minQuality
           and (organ.age or math.huge) <= contract.maxAge
           and organ.bloodType == contract.bloodType
        then
            local paid, amount = addMoney(source, contract.payout, 'Organ contract')
            if not paid then return failure('payment_failed') end

            table.remove(organs, i)
            metadata.organs = organs
            metadata.lastUpdate = os.time()
            metadata.coolantUntil = metadata.coolantUntil or 0
            if not inventorySetMetadata(source, slot.slot, metadata) then
                logWarn('completeContract', ('paid $%s but the cooler metadata could not be updated for player %s'):format(amount, source))
                return failure('inventory_error')
            end

            table.remove(contracts, index)
            reputation[source] = (reputation[source] or 0) + contract.reputation
            return { success = true, payout = amount, reputation = contract.reputation }
        end
    end

    return failure('no_matching_organ')
end)

local consumableItems = {
    [Config.Items.magicDust] = true,
    [Config.Items.scalpel] = true,
    [Config.Items.bonesaw] = true,
    [Config.MedicalEquipment.surgicalKit] = true,
    [Config.MedicalEquipment.preservationSolution] = true,
    [Config.Preservation.coolantItem] = true,
}

lib.callback.register('custom_organ_harvest:consumeItem', function(source, item, count)
    if type(item) ~= 'string' or not consumableItems[item] then
        logWarn('consumeItem', ('player %s requested removal of unsupported item "%s"'):format(source, tostring(item)))
        return failure('invalid_item')
    end

    local amount = tonumber(count) or 1
    if amount ~= math.floor(amount) or amount < 1 then
        logWarn('consumeItem', ('player %s requested invalid count "%s"'):format(source, tostring(count)))
        return failure('invalid_count')
    end

    local removed = inventoryRemove(source, item, amount)
    if removed == nil then return failure('inventory_error') end
    if not removed then return failure('missing_item') end
    return { success = true }
end)

lib.callback.register('custom_organ_harvest:sedatePed', function(source, netId)
    if not netId then return failure('invalid_target') end

    if not pedOrgans[netId] then
        local removed = inventoryRemove(source, Config.Items.magicDust, 1)
        if removed == nil then return failure('inventory_error') end
        if not removed then return failure('no_magic_dust') end
        pedOrgans[netId] = buildPedOrgans()
    end

    return { success = true }
end)

lib.callback.register('custom_organ_harvest:inspectPed', function(source, netId)
    if not netId then return failure('invalid_target') end

    local scalpels = inventoryCount(source, Config.Items.scalpel)
    if not scalpels then return failure('inventory_error') end
    if scalpels <= 0 then return failure('no_scalpel') end

    if Config.MedicalEquipment.inspect.requireScanner then
        local scanners = inventoryCount(source, Config.MedicalEquipment.portableScanner)
        if not scanners then return failure('inventory_error') end
        if scanners <= 0 then return failure('no_scanner') end
    end

    local organs = pedOrgans[netId]
    if not organs or #organs == 0 then
        pedOrgans[netId] = nil
        return failure('no_organs')
    end

    local removed = inventoryRemove(source, Config.Items.scalpel, 1)
    if removed == nil then return failure('inventory_error') end
    if not removed then return failure('no_scalpel') end

    local index = math.random(1, #organs)
    local organ = organs[index]
    inspections[source] = { organ = organ, netId = netId, index = index }
    return { success = true, organ = organ }
end)

lib.callback.register('custom_organ_harvest:extractOrgan', function(source, netId, weaponHash)
    if not netId then return failure('invalid_target') end

    local bonesaws = inventoryCount(source, Config.Items.bonesaw)
    if not bonesaws then return failure('inventory_error') end
    if bonesaws <= 0 then return failure('no_bonesaw') end

    if Config.MedicalEquipment.extract.requireSurgicalKit then
        local kits = inventoryCount(source, Config.MedicalEquipment.surgicalKit)
        if not kits then return failure('inventory_error') end
        if kits <= 0 then return failure('no_surgical_kit') end
    end

    local data = inspections[source]
    if not data or data.netId ~= netId then return failure('not_inspected') end

    local organs = pedOrgans[netId]
    if not organs then
        inspections[source] = nil
        return failure('no_organs')
    end

    local found
    for i, o in ipairs(organs) do
        if o.name == data.organ.name then
            found = i
            break
        end
    end
    if not found then
        inspections[source] = nil
        return failure('no_organs')
    end

    -- Validate cooler space before consuming anything, otherwise the tools are
    -- destroyed for nothing when there is nowhere to store the organ.
    local slot, coolerError = findCooler(source)
    if not slot then return failure(coolerError) end

    local removedBonesaw = inventoryRemove(source, Config.Items.bonesaw, 1)
    if removedBonesaw == nil then return failure('inventory_error') end
    if not removedBonesaw then return failure('no_bonesaw') end

    if Config.MedicalEquipment.extract.requireSurgicalKit and Config.MedicalEquipment.extract.consumeSurgicalKit then
        if inventoryRemove(source, Config.MedicalEquipment.surgicalKit, 1) == nil then
            return failure('inventory_error')
        end
    end

    local preservationCount = inventoryCount(source, Config.MedicalEquipment.preservationSolution) or 0
    local usePreservation = preservationCount > 0 and Config.MedicalEquipment.extract.consumePreservation
    if usePreservation then
        local removedPreservation = inventoryRemove(source, Config.MedicalEquipment.preservationSolution, 1)
        if removedPreservation == nil then return failure('inventory_error') end
        usePreservation = removedPreservation and true or false
    end

    local organ = organs[found]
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

    local metadata = slot.metadata or {}
    local coolerOrgans = metadata.organs or {}
    if #coolerOrgans >= Config.MaxCoolerStorage then return failure('cooler_full') end

    table.insert(coolerOrgans, donor)
    metadata.BoxSerial = metadata.BoxSerial or generateSerial()
    metadata.organs = coolerOrgans
    metadata.lastUpdate = os.time()
    metadata.coolantUntil = metadata.coolantUntil or 0
    if not inventorySetMetadata(source, slot.slot, metadata) then
        -- The organ was never stored, so leave it on the body for another attempt.
        return failure('inventory_error')
    end

    table.remove(organs, found)
    if #organs == 0 then
        pedOrgans[netId] = nil
    end
    inspections[source] = nil

    return { success = true, organ = donor }
end)

lib.callback.register('custom_organ_harvest:sellOrgans', function(source, buyerId)
    local buyer = findBuyerById(buyerId)
    if not buyer then return failure('invalid_buyer') end

    local playerPed = GetPlayerPed(source)
    if not playerPed or playerPed == 0 then
        logWarn('sellOrgans', ('could not resolve a ped for player %s'):format(source))
        return failure('invalid_player')
    end

    local playerCoords = GetEntityCoords(playerPed)
    if #(playerCoords - buyer.coords) > 5.0 then return failure('too_far') end

    local data = market[buyerId]
    if not data then return failure('market_unavailable') end

    local slot, err = findAnyCooler(source)
    if not slot then return failure(err) end

    local metadata = updateCoolerSlot(source, slot)
    if not metadata then return failure('inventory_error') end

    local organs = metadata.organs or {}
    if #organs == 0 then return failure('no_organs') end

    local total = 0
    local sold = 0
    for _, organ in ipairs(organs) do
        if not organ.spoiled then
            local price = getMarketPrice(buyerId, organ)
            if price > 0 then
                local quality = organ.quality or 100
                total = total + (price * (quality / 100))
                sold = sold + 1
                data.demands[organ.name] = math.max(0, (data.demands[organ.name] or 0) - 1)
            end
        end
    end

    if sold == 0 then return failure('no_sellable_organs') end

    local paid, amount = addMoney(source, total, ('Organ sale to %s'):format(buyerId))
    if not paid then return failure('payment_failed') end

    metadata.organs = {}
    metadata.lastUpdate = os.time()
    metadata.coolantUntil = metadata.coolantUntil or 0
    if not inventorySetMetadata(source, slot.slot, metadata) then
        logWarn('sellOrgans', ('paid $%s but the cooler could not be emptied for player %s'):format(amount, source))
        return failure('inventory_error')
    end

    return { success = true, total = amount }
end)

lib.callback.register('custom_organ_harvest:getMarketInfo', function(source, buyerId)
    local buyer = findBuyerById(buyerId)
    if not buyer then return failure('invalid_buyer') end

    local data = market[buyerId]
    if not data then return failure('market_unavailable') end

    local organNames = {}
    for _, organ in ipairs(Config.Organs) do
        organNames[organ.name] = organ.label
    end

    local demands = {}
    for name, count in pairs(data.demands) do
        table.insert(demands, { name = name, label = organNames[name] or name, count = count })
    end

    return {
        success = true,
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
    local removed = inventoryRemove(source, Config.Items.hackZero, 1)
    if removed == nil then return failure('inventory_error') end
    if not removed then return failure('no_hack_zero') end

    local paid, amount = addMoney(source, 500, 'Hack zero reward')
    if not paid then
        logWarn('useHackZero', ('consumed %s for player %s but the payout failed'):format(Config.Items.hackZero, source))
        return failure('payment_failed')
    end

    return { success = true, amount = amount }
end)

lib.callback.register('custom_organ_harvest:getCoolerInfo', function(source)
    local slot, err = findAnyCooler(source)
    if not slot then return failure(err) end

    local metadata = updateCoolerSlot(source, slot)
    if not metadata then return failure('inventory_error') end

    return {
        success = true,
        organs = metadata.organs or {},
        coolantUntil = metadata.coolantUntil or 0,
        lastUpdate = metadata.lastUpdate or os.time(),
    }
end)

lib.callback.register('custom_organ_harvest:refillCoolant', function(source)
    local slot, err = findAnyCooler(source)
    if not slot then return failure(err) end

    local removed = inventoryRemove(source, Config.Preservation.coolantItem, 1)
    if removed == nil then return failure('inventory_error') end
    if not removed then return failure('no_coolant') end

    local metadata = slot.metadata or {}
    local now = os.time()
    local current = metadata.coolantUntil or now
    if current < now then current = now end
    metadata.coolantUntil = math.min(current + (Config.Preservation.coolantMinutes * 60), now + (Config.Preservation.coolantMaxStack * 60))
    metadata.lastUpdate = now
    if not inventorySetMetadata(source, slot.slot, metadata) then
        logWarn('refillCoolant', ('consumed %s for player %s but the cooler metadata could not be updated'):format(Config.Preservation.coolantItem, source))
        return failure('inventory_error')
    end

    return { success = true, coolantUntil = metadata.coolantUntil }
end)

AddEventHandler('playerDropped', function()
    local player = source
    inspections[player] = nil
    playerRisk[player] = nil
    lastAlert[player] = nil
    evidence[player] = nil
    activeContracts[player] = nil
    lastContractRequest[player] = nil
    reputation[player] = nil
end)
