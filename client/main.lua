local sedatedPeds = {}
local inspectedPeds = {}
local harvestedPeds = {}
local carryingPed
local carriedPeds = {}

local function getWitnessCount(coords, range)
    local count = 0
    local peds = GetGamePool('CPed')
    for _, ped in ipairs(peds) do
        if ped ~= cache.ped and not IsPedAPlayer(ped) and not IsEntityDead(ped) then
            if #(GetEntityCoords(ped) - coords) < range then
                count = count + 1
            end
        end
    end
    return count
end

local function isInCctv(coords)
    if not Config.Crime or not Config.Crime.enabled or not Config.Crime.cctv or not Config.Crime.cctv.enabled then return false end
    for _, camera in ipairs(Config.Crime.cctv.cameras) do
        if #(coords - camera) < Config.Crime.cctv.range then
            return true
        end
    end
    return false
end

local function checkCrime(action, coords)
    local witnesses = getWitnessCount(coords, 20.0)
    local cctv = isInCctv(coords)
    local alerted = lib.callback.await('custom_organ_harvest:crimeCheck', false, action, coords, { witnesses = witnesses, cctv = cctv })
    if alerted then
        lib.notify({ title = 'Reported!', description = 'The police have been alerted', type = 'error' })
    end
end

RegisterNetEvent('custom_organ_harvest:client:spawnEvidence', function(coords, evType)
    if evType == 'blood' and Config.Crime and Config.Crime.blood and Config.Crime.blood.prop then
        local model = joaat(Config.Crime.blood.prop)
        RequestModel(model)
        while not HasModelLoaded(model) do Wait(0) end
        local prop = CreateObject(model, coords.x, coords.y, coords.z, false, false, false)
        PlaceObjectOnGroundProperly(prop)
        SetEntityAsNoLongerNeeded(prop)
        SetModelAsNoLongerNeeded(model)
    end
end)

local function isSedated(entity)
    return sedatedPeds[entity] == true
end

local function isInspected(entity)
    return inspectedPeds[entity] ~= nil
end

local function isHarvested(entity)
    return harvestedPeds[entity] == true
end

local function playAnim(dict, clip)
    lib.requestAnimDict(dict)
    TaskPlayAnim(cache.ped, dict, clip, 8.0, -8.0, -1, 1, 0, false, false, false)
end

local function stopAnim()
    ClearPedTasks(cache.ped)
end

local function dropBody()
    if not carryingPed or not DoesEntityExist(carryingPed) then
        carryingPed = nil
        stopAnim()
        return
    end

    DetachEntity(carryingPed, true, true)
    SetEntityCollision(carryingPed, true, true)
    SetEntityVisible(carryingPed, true)

    local coords = GetEntityCoords(cache.ped)
    local _, groundZ = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z, false)
    SetEntityCoords(carryingPed, coords.x, coords.y, groundZ, false, false, false, false)
    SetPedToRagdoll(carryingPed, 1000, 1000, 0, false, false, false)

    checkCrime('drop', GetEntityCoords(carryingPed))
    carryingPed = nil
    stopAnim()
    lib.notify({ title = 'Body dropped', type = 'info' })
end

-- Buyer NPCs
CreateThread(function()
    for _, buyer in ipairs(Config.Buyers) do
        local model = joaat(buyer.model)
        RequestModel(model)
        while not HasModelLoaded(model) do Wait(0) end

        local ped = CreatePed(4, model, buyer.coords.x, buyer.coords.y, buyer.coords.z, buyer.heading, true, false)
        FreezeEntityPosition(ped, true)
        SetEntityInvincible(ped, true)
        SetBlockingOfNonTemporaryEvents(ped, true)
        SetModelAsNoLongerNeeded(model)

        if buyer.blip and buyer.blip.enabled then
            local blip = AddBlipForCoord(buyer.coords.x, buyer.coords.y, buyer.coords.z)
            SetBlipSprite(blip, buyer.blip.sprite)
            SetBlipColour(blip, buyer.blip.colour)
            SetBlipScale(blip, buyer.blip.scale)
            SetBlipAsShortRange(blip, true)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentSubstringPlayerName(buyer.blip.label)
            EndTextCommandSetBlipName(blip)
        end

        exports.ox_target:addLocalEntity(ped, {
            {
                name = 'request_contract_' .. buyer.id,
                icon = 'fa-solid fa-clipboard-list',
                label = 'Request contract',
                onSelect = function()
                    local contract = lib.callback.await('custom_organ_harvest:requestContract', false)
                    if contract then
                        lib.notify({ title = 'New contract', description = ('Need: %s (%s%%+, age ≤%s, %s)'):format(contract.organLabel, contract.minQuality, contract.maxAge, contract.bloodType), type = 'success' })
                    else
                        lib.notify({ title = 'No contract', description = 'Too many active contracts or on cooldown', type = 'error' })
                    end
                end
            },
            {
                name = 'view_contracts_' .. buyer.id,
                icon = 'fa-solid fa-list-check',
                label = 'View contracts',
                onSelect = function()
                    exports.custom_organ_harvest.openContracts()
                end
            },
            {
                name = 'sell_organs_' .. buyer.id,
                icon = 'fa-solid fa-hand-holding-dollar',
                label = ('Sell organs (%s)'):format(buyer.label),
                items = Config.Items.cooler,
                onSelect = function()
                    local info = lib.callback.await('custom_organ_harvest:getMarketInfo', false, buyer.id)
                    if not info then
                        lib.notify({ title = 'Market unavailable', type = 'error' })
                        return
                    end

                    local lines = {}
                    table.insert(lines, ('Price multiplier: %.2fx'):format(info.multiplier))
                    if info.rareRequest then
                        table.insert(lines, ('Rare request: %s (x%.2f bonus)'):format(info.rareRequestLabel, info.rareRequestBonus))
                    end
                    if info.bloodType then
                        table.insert(lines, ('Blood type bonus: %s (x%.2f)'):format(info.bloodType, info.bloodTypeBonus))
                    end
                    table.insert(lines, 'Demand:')
                    for _, demand in ipairs(info.demands) do
                        table.insert(lines, ('  %s: %s left'):format(demand.label, demand.count))
                    end

                    local confirm = lib.alertDialog({
                        header = info.label,
                        content = table.concat(lines, '\n'),
                        centered = true,
                        cancel = true,
                    })

                    if confirm then
                        local total = lib.callback.await('custom_organ_harvest:sellOrgans', false, buyer.id)
                        if total and total > 0 then
                            lib.notify({ title = 'Sold', description = ('Earned $%s'):format(total), type = 'success' })
                        elseif total == 0 then
                            lib.notify({ title = 'No sale', description = 'No sellable organs or no demand', type = 'error' })
                        else
                            lib.notify({ title = 'Sale failed', type = 'error' })
                        end
                    end
                end
            }
        })
    end
end)

-- Global ped options
exports.ox_target:addGlobalPed({
    {
        name = 'sedate_ped',
        icon = 'fa-solid fa-wind',
        label = 'Sedate with magic dust',
        items = Config.Items.magicDust,
        canInteract = function(entity)
            return not isSedated(entity) and not IsPedAPlayer(entity) and not IsEntityDead(entity)
        end,
        onSelect = function(data)
            local entity = data.entity

            if lib.progressBar({
                duration = Config.SedateDuration,
                label = 'Sedating target...',
                useWhileDead = false,
                canCancel = true,
                disable = { move = true, car = true, combat = true },
                anim = { dict = 'mini@repair', clip = 'fixing_a_ped' }
            }) then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local used = lib.callback.await('custom_organ_harvest:sedatePed', false, netId)
                if used then
                    SetPedToRagdoll(entity, 2000, 2000, 0, false, false, false)
                    SetEntityHealth(entity, 0)
                    sedatedPeds[entity] = true
                    checkCrime('sedate', GetEntityCoords(entity))
                    stopAnim()
                    lib.notify({ title = 'Sedated', description = 'You can now inspect the body', type = 'success' })
                else
                    stopAnim()
                    lib.notify({ title = 'Sedation failed', description = 'No magic dust', type = 'error' })
                end
            else
                stopAnim()
            end
        end
    },
    {
        name = 'pickup_ped',
        icon = 'fa-solid fa-hand-holding',
        label = 'Pick up body',
        canInteract = function(entity)
            return isSedated(entity) and not isHarvested(entity)
        end,
        onSelect = function(data)
            local entity = data.entity
            if carryingPed then return end

            lib.requestAnimDict(Config.Carry.animDict)
            TaskPlayAnim(cache.ped, Config.Carry.animDict, Config.Carry.animClip, 8.0, -8.0, -1, 49, 0, false, false, false)
            AttachEntityToEntity(
                entity, cache.ped, GetPedBoneIndex(cache.ped, Config.Carry.boneIndex),
                Config.Carry.offset.x, Config.Carry.offset.y, Config.Carry.offset.z,
                Config.Carry.rotation.x, Config.Carry.rotation.y, Config.Carry.rotation.z,
                false, false, false, false, 2, true
            )
            carryingPed = entity
            checkCrime('carry', GetEntityCoords(carryingPed))
            lib.notify({ title = 'Body picked up', type = 'info' })
        end
    },
    {
        name = 'inspect_ped',
        icon = 'fa-solid fa-eye',
        label = 'Inspect organs (scalpel + scanner)',
        items = { Config.Items.scalpel, Config.MedicalEquipment.portableScanner },
        canInteract = function(entity)
            return isSedated(entity) and not isInspected(entity)
        end,
        onSelect = function(data)
            local entity = data.entity
            if lib.progressBar({
                duration = Config.InspectDuration,
                label = 'Inspecting organs...',
                useWhileDead = false,
                canCancel = true,
                disable = { move = true, car = true, combat = true },
                anim = { dict = 'mini@repair', clip = 'fixing_a_ped' }
            }) then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local organ = lib.callback.await('custom_organ_harvest:inspectPed', false, netId)
                if organ then
                    inspectedPeds[entity] = organ
                    checkCrime('inspect', GetEntityCoords(entity))
                    stopAnim()
                    lib.notify({ title = 'Inspection complete', description = ('Found: %s'):format(organ.label), type = 'success' })
                else
                    stopAnim()
                    harvestedPeds[entity] = true
                    lib.notify({ title = 'No organs left', description = 'The body has been fully harvested', type = 'error' })
                end
            else
                stopAnim()
            end
        end
    },
    {
        name = 'extract_ped',
        icon = 'fa-solid fa-skull',
        label = 'Extract organ (bonesaw + kit)',
        items = { Config.Items.bonesaw, Config.MedicalEquipment.surgicalKit },
        canInteract = function(entity)
            return isInspected(entity) and not isHarvested(entity)
        end,
        onSelect = function(data)
            local entity = data.entity
            local organ = inspectedPeds[entity]
            if not organ then return end

            if lib.progressBar({
                duration = organ.time or Config.ExtractDuration,
                label = 'Extracting organ...',
                useWhileDead = false,
                canCancel = true,
                disable = { move = true, car = true, combat = true },
                anim = { dict = 'mini@repair', clip = 'fixing_a_ped' }
            }) then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local weapon = GetPedCauseOfDeath(entity) or 0
                local added = lib.callback.await('custom_organ_harvest:extractOrgan', false, netId, weapon)
                if added then
                    inspectedPeds[entity] = nil
                    checkCrime('extract', GetEntityCoords(entity))
                    stopAnim()
                    local status = added.damaged and ' (damaged)' or ''
                    lib.notify({ title = 'Organ extracted', description = ('%s%s stored in cooler (quality: %s%%)'):format(added.label, status, added.quality), type = added.damaged and 'warning' or 'success' })
                else
                    stopAnim()
                    lib.notify({ title = 'No room', description = 'Get a transplant cooler or it is full', type = 'error' })
                end
            else
                stopAnim()
            end
        end
    }
})

-- Item exports
exports('useHackZero', function()
    local result = lib.callback.await('custom_organ_harvest:useHackZero', false)
    if result then
        lib.notify({ title = 'Hack success', description = 'You gained $500 and a market lead', type = 'success' })
    else
        lib.notify({ title = 'Hack failed', description = 'No hack zero left', type = 'error' })
    end
end)

exports('useCooler', function()
    local info = lib.callback.await('custom_organ_harvest:getCoolerInfo', false)
    if not info then
        lib.notify({ title = 'No cooler', type = 'error' })
        return
    end

    local now = os.time()
    local options = {}

    local coolantText = 'No active cooling - organs will spoil faster'
    if (info.coolantUntil or 0) > now then
        local remaining = math.floor((info.coolantUntil - now) / 60)
        coolantText = ('Coolant active: ~%s min remaining'):format(remaining)
    end

    table.insert(options, {
        title = 'Cooler Status',
        description = coolantText,
        icon = 'fa-solid fa-snowflake',
    })

    if #info.organs == 0 then
        table.insert(options, {
            title = 'Empty',
            description = 'No organs stored',
            icon = 'fa-solid fa-box-open',
        })
    else
        for _, organ in ipairs(info.organs) do
            local label = organ.label or organ.name or 'Unknown'
            local quality = organ.quality or 100
            local status = organ.spoiled and 'SPOILED' or ('Quality: %s%%'):format(quality)
            local harvested = organ.harvestedAt and os.date('%Y-%m-%d %H:%M:%S', organ.harvestedAt) or '?'
            local expires = organ.expiresAt and os.date('%Y-%m-%d %H:%M:%S', organ.expiresAt) or '?'
            table.insert(options, {
                title = ('%s - %s'):format(label, status),
                description = ('Blood: %s\nAge: %s | Sex: %s\nCause: %s\nHarvested: %s\nExpires: %s\nDonor: %s'):format(
                    organ.bloodType or '?',
                    organ.age or '?',
                    organ.sex or '?',
                    organ.causeOfDeath or '?',
                    harvested,
                    expires,
                    organ.donorId or '?'
                ),
                icon = organ.spoiled and 'fa-solid fa-trash' or 'fa-solid fa-heart-pulse',
            })
        end
    end

    lib.registerContext({
        id = 'custom_organ_harvest_cooler',
        title = 'Transplant Cooler',
        options = options,
    })
    lib.showContext('custom_organ_harvest_cooler')
end)

exports('refillCoolant', function()
    local ok = lib.callback.await('custom_organ_harvest:refillCoolant', false)
    if ok then
        lib.notify({ title = 'Coolant added', type = 'success' })
    else
        lib.notify({ title = 'No coolant or cooler', type = 'error' })
    end
end)

exports('openContracts', function()
    local contracts = lib.callback.await('custom_organ_harvest:getContracts', false)
    if not contracts or #contracts == 0 then
        lib.notify({ title = 'No active contracts', type = 'info' })
        return
    end

    local options = {}
    for _, contract in ipairs(contracts) do
        local expires = os.date('%Y-%m-%d %H:%M:%S', contract.expiresAt)
        table.insert(options, {
            title = ('%s | %s%%+ | age ≤ %s | %s'):format(contract.organLabel, contract.minQuality, contract.maxAge, contract.bloodType),
            description = ('Difficulty %s | Payout $%s | Rep +%s | Expires %s'):format(contract.difficulty, contract.payout, contract.reputation, expires),
            onSelect = function()
                local ok = lib.callback.await('custom_organ_harvest:completeContract', false, contract.id)
                if ok then
                    lib.notify({ title = 'Contract completed', description = ('Earned $%s and %s rep'):format(contract.payout, contract.reputation), type = 'success' })
                else
                    lib.notify({ title = 'Contract not completed', description = 'You do not have a matching organ', type = 'error' })
                end
            end,
        })
    end

    lib.registerContext({
        id = 'custom_organ_harvest_contracts',
        title = 'Organ Contracts',
        options = options,
    })
    lib.showContext('custom_organ_harvest_contracts')
end)

lib.addKeybind({
    name = 'drop_body',
    description = 'Drop carried body',
    defaultKey = Config.Carry.dropKey,
    onPressed = function()
        if carryingPed then
            dropBody()
        end
    end
})

exports.ox_target:addGlobalVehicle({
    {
        name = 'body_trunk',
        icon = 'fa-solid fa-truck-ramp-box',
        label = 'Body trunk',
        onSelect = function(data)
            local vehicle = data.entity

            if carryingPed then
                if not DoesEntityExist(carryingPed) then
                    carryingPed = nil
                    return
                end

                DetachEntity(carryingPed, true, true)
                SetEntityVisible(carryingPed, false)
                SetEntityCollision(carryingPed, false, false)
                FreezeEntityPosition(carryingPed, true)
                SetEntityCoords(carryingPed, GetEntityCoords(vehicle), false, false, false, false)
                carriedPeds[vehicle] = carryingPed
                carryingPed = nil
                stopAnim()
                lib.notify({ title = 'Body stored', type = 'success' })
            elseif carriedPeds[vehicle] then
                local ped = carriedPeds[vehicle]
                if not DoesEntityExist(ped) then
                    carriedPeds[vehicle] = nil
                    return
                end

                SetEntityVisible(ped, true)
                SetEntityCollision(ped, true, true)
                FreezeEntityPosition(ped, false)
                local coords = GetOffsetFromEntityInWorldCoords(vehicle, 0.0, -2.5, 0.0)
                local _, groundZ = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z, false)
                SetEntityCoords(ped, coords.x, coords.y, groundZ, false, false, false, false)
                SetPedToRagdoll(ped, 1000, 1000, 0, false, false, false)
                carriedPeds[vehicle] = nil
                lib.notify({ title = 'Body removed', type = 'success' })
            else
                lib.notify({ title = 'No body', description = 'You are not carrying a body and this trunk is empty', type = 'error' })
            end
        end
    }
})
