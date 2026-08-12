local notify = ClientUtils.notify
local stopAnim = ClientUtils.stopAnim
local medicalProgress = ClientUtils.medicalProgress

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
        notify('Reported!', 'The police have been alerted', 'error')
    end
end

RegisterNetEvent('custom_organ_harvest:client:spawnEvidence', function(coords, evType)
    if evType == 'blood' and Config.Crime and Config.Crime.blood and Config.Crime.blood.prop then
        local model = ClientUtils.loadModel(Config.Crime.blood.prop)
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

local function dropBody()
    if not carryingPed or not DoesEntityExist(carryingPed) then
        carryingPed = nil
        stopAnim()
        return
    end

    DetachEntity(carryingPed, true, true)
    ClientUtils.setPedStored(carryingPed, false)

    ClientUtils.placePedOnGround(carryingPed, GetEntityCoords(cache.ped))

    checkCrime('drop', GetEntityCoords(carryingPed))
    carryingPed = nil
    stopAnim()
    notify('Body dropped', nil, 'info')
end

-- Buyer NPCs
CreateThread(function()
    for _, buyer in ipairs(Config.Buyers) do
        local model = ClientUtils.loadModel(buyer.model)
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
                        notify('New contract', ('Need: %s (%s%%+, age ≤%s, %s)'):format(contract.organLabel, contract.minQuality, contract.maxAge, contract.bloodType), 'success')
                    else
                        notify('No contract', 'Too many active contracts or on cooldown', 'error')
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
                        notify('Market unavailable', nil, 'error')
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
                            notify('Sold', ('Earned $%s'):format(total), 'success')
                        elseif total == 0 then
                            notify('No sale', 'No sellable organs or no demand', 'error')
                        else
                            notify('Sale failed', nil, 'error')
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

            if medicalProgress(Config.SedateDuration, 'Sedating target...') then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local used = lib.callback.await('custom_organ_harvest:sedatePed', false, netId)
                if used then
                    SetPedToRagdoll(entity, 2000, 2000, 0, false, false, false)
                    SetEntityHealth(entity, 0)
                    sedatedPeds[entity] = true
                    checkCrime('sedate', GetEntityCoords(entity))
                    stopAnim()
                    notify('Sedated', 'You can now inspect the body', 'success')
                else
                    stopAnim()
                    notify('Sedation failed', 'No magic dust', 'error')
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
            notify('Body picked up', nil, 'info')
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
            if medicalProgress(Config.InspectDuration, 'Inspecting organs...') then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local organ = lib.callback.await('custom_organ_harvest:inspectPed', false, netId)
                if organ then
                    inspectedPeds[entity] = organ
                    checkCrime('inspect', GetEntityCoords(entity))
                    stopAnim()
                    notify('Inspection complete', ('Found: %s'):format(organ.label), 'success')
                else
                    stopAnim()
                    harvestedPeds[entity] = true
                    notify('No organs left', 'The body has been fully harvested', 'error')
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

            if medicalProgress(organ.time or Config.ExtractDuration, 'Extracting organ...') then
                local netId = NetworkGetNetworkIdFromEntity(entity)
                local weapon = GetPedCauseOfDeath(entity) or 0
                local added = lib.callback.await('custom_organ_harvest:extractOrgan', false, netId, weapon)
                if added then
                    inspectedPeds[entity] = nil
                    checkCrime('extract', GetEntityCoords(entity))
                    stopAnim()
                    local status = added.damaged and ' (damaged)' or ''
                    notify('Organ extracted', ('%s%s stored in cooler (quality: %s%%)'):format(added.label, status, added.quality), added.damaged and 'warning' or 'success')
                else
                    stopAnim()
                    notify('No room', 'Get a transplant cooler or it is full', 'error')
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
        notify('Hack success', 'You gained $500 and a market lead', 'success')
    else
        notify('Hack failed', 'No hack zero left', 'error')
    end
end)

exports('useCooler', function()
    local info = lib.callback.await('custom_organ_harvest:getCoolerInfo', false)
    if not info then
        notify('No cooler', nil, 'error')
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
            local harvested = Utils.formatTimestamp(organ.harvestedAt)
            local expires = Utils.formatTimestamp(organ.expiresAt)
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

    ClientUtils.showMenu('custom_organ_harvest_cooler', 'Transplant Cooler', options)
end)

exports('refillCoolant', function()
    local ok = lib.callback.await('custom_organ_harvest:refillCoolant', false)
    if ok then
        notify('Coolant added', nil, 'success')
    else
        notify('No coolant or cooler', nil, 'error')
    end
end)

exports('openContracts', function()
    local contracts = lib.callback.await('custom_organ_harvest:getContracts', false)
    if not contracts or #contracts == 0 then
        notify('No active contracts', nil, 'info')
        return
    end

    local options = {}
    for _, contract in ipairs(contracts) do
        local expires = Utils.formatTimestamp(contract.expiresAt)
        table.insert(options, {
            title = ('%s | %s%%+ | age ≤ %s | %s'):format(contract.organLabel, contract.minQuality, contract.maxAge, contract.bloodType),
            description = ('Difficulty %s | Payout $%s | Rep +%s | Expires %s'):format(contract.difficulty, contract.payout, contract.reputation, expires),
            onSelect = function()
                local ok = lib.callback.await('custom_organ_harvest:completeContract', false, contract.id)
                if ok then
                    notify('Contract completed', ('Earned $%s and %s rep'):format(contract.payout, contract.reputation), 'success')
                else
                    notify('Contract not completed', 'You do not have a matching organ', 'error')
                end
            end,
        })
    end

    ClientUtils.showMenu('custom_organ_harvest_contracts', 'Organ Contracts', options)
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
                ClientUtils.setPedStored(carryingPed, true)
                SetEntityCoords(carryingPed, GetEntityCoords(vehicle), false, false, false, false)
                carriedPeds[vehicle] = carryingPed
                carryingPed = nil
                stopAnim()
                notify('Body stored', nil, 'success')
            elseif carriedPeds[vehicle] then
                local ped = carriedPeds[vehicle]
                if not DoesEntityExist(ped) then
                    carriedPeds[vehicle] = nil
                    return
                end

                ClientUtils.setPedStored(ped, false)
                ClientUtils.placePedOnGround(ped, GetOffsetFromEntityInWorldCoords(vehicle, 0.0, -2.5, 0.0))
                carriedPeds[vehicle] = nil
                notify('Body removed', nil, 'success')
            else
                notify('No body', 'You are not carrying a body and this trunk is empty', 'error')
            end
        end
    }
})
