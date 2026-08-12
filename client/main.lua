local resourceName = GetCurrentResourceName()

local sedatedPeds = {}
local inspectedPeds = {}
local harvestedPeds = {}
local carryingPed
local carriedPeds = {}

local errorMessages = {
    disabled = { title = 'Unavailable', description = 'This feature is disabled on this server' },
    cooldown = { title = 'Slow down', description = 'You have to wait before requesting another contract' },
    max_active = { title = 'No contract', description = 'You already have the maximum number of active contracts' },
    unknown_contract = { title = 'Contract not found', description = 'That contract no longer exists' },
    expired = { title = 'Contract expired', description = 'The deadline has passed' },
    no_matching_organ = { title = 'Contract not completed', description = 'You do not have a matching organ' },
    invalid_buyer = { title = 'Unknown buyer', description = 'This buyer is not available' },
    invalid_player = { title = 'Sale failed', description = 'The server could not verify your position' },
    invalid_target = { title = 'Invalid target', description = 'The body could not be identified' },
    too_far = { title = 'Too far away', description = 'Get closer to the buyer' },
    market_unavailable = { title = 'Market unavailable', description = 'This buyer has no prices right now' },
    no_cooler = { title = 'No cooler', description = 'You need a transplant cooler' },
    cooler_full = { title = 'Cooler full', description = 'Your transplant cooler has no free space' },
    no_organs = { title = 'No organs left', description = 'The body has been fully harvested' },
    no_sellable_organs = { title = 'No sale', description = 'Nothing in your cooler is worth anything here' },
    no_magic_dust = { title = 'Sedation failed', description = 'You have no magic dust' },
    no_scalpel = { title = 'Inspection failed', description = 'You need a scalpel' },
    no_scanner = { title = 'Inspection failed', description = 'You need a portable scanner' },
    no_bonesaw = { title = 'Extraction failed', description = 'You need a bonesaw' },
    no_surgical_kit = { title = 'Extraction failed', description = 'You need a surgical kit' },
    no_coolant = { title = 'No coolant', description = 'You have no dry ice' },
    no_hack_zero = { title = 'Hack failed', description = 'You have no hack zero left' },
    not_inspected = { title = 'Extraction failed', description = 'Inspect the body again before extracting' },
    invalid_item = { title = 'Failed', description = 'That item cannot be used here' },
    invalid_count = { title = 'Failed', description = 'Invalid item amount' },
    missing_item = { title = 'Failed', description = 'You do not have that item' },
    payment_failed = { title = 'Payment failed', description = 'The payment could not be processed, contact an admin' },
    inventory_error = { title = 'Inventory error', description = 'Your inventory could not be updated, try again' },
    callback_failed = { title = 'Server error', description = 'The server did not respond, try again' },
}

local function logError(context, err)
    print(('[%s] [ERROR] %s: %s'):format(resourceName, context, tostring(err)))
end

local function notifyError(code, context)
    local message = errorMessages[code]
    if not message then
        logError(context or 'notifyError', ('unmapped error code "%s"'):format(tostring(code)))
        message = { title = 'Failed', description = 'Something went wrong' }
    end
    lib.notify({ title = message.title, description = message.description, type = 'error' })
end

--- Awaits a server callback, surfacing transport errors instead of hanging on nil.
local function requestServer(name, ...)
    local ok, result = pcall(lib.callback.await, name, false, ...)
    if not ok then
        logError(('callback %s'):format(name), result)
        return nil
    end
    return result
end

--- Awaits a callback that answers with { success = ..., error = ... }.
--- Returns the response on success, or nil after notifying the player.
local function requestResult(name, ...)
    local response = requestServer(name, ...)
    if type(response) ~= 'table' then
        if response ~= nil then
            logError(('callback %s'):format(name), ('unexpected response type %s'):format(type(response)))
        end
        notifyError('callback_failed', name)
        return nil
    end

    if not response.success then
        notifyError(response.error, name)
        return nil, response.error
    end

    return response
end

local function loadModel(model, context)
    if not IsModelValid(model) then
        logError(context, ('invalid model %s'):format(tostring(model)))
        return false
    end

    RequestModel(model)
    local deadline = GetGameTimer() + 10000
    while not HasModelLoaded(model) do
        if GetGameTimer() > deadline then
            logError(context, ('timed out loading model %s'):format(tostring(model)))
            return false
        end
        Wait(0)
    end

    return true
end

local function loadAnimDict(dict, context)
    local ok, err = pcall(lib.requestAnimDict, dict)
    if not ok then
        logError(context, ('could not load anim dict %s: %s'):format(tostring(dict), tostring(err)))
        return false
    end
    return true
end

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
    local alerted = requestServer('custom_organ_harvest:crimeCheck', action, coords, { witnesses = witnesses, cctv = cctv })
    if alerted == nil then
        logError('checkCrime', ('no crime check response for action "%s"'):format(tostring(action)))
        return
    end
    if alerted then
        lib.notify({ title = 'Reported!', description = 'The police have been alerted', type = 'error' })
    end
end

RegisterNetEvent('custom_organ_harvest:client:spawnEvidence', function(coords, evType)
    if evType == 'blood' and Config.Crime and Config.Crime.blood and Config.Crime.blood.prop then
        local model = joaat(Config.Crime.blood.prop)
        if not loadModel(model, 'spawnEvidence') then return end

        local prop = CreateObject(model, coords.x, coords.y, coords.z, false, false, false)
        SetModelAsNoLongerNeeded(model)
        if not prop or prop == 0 then
            logError('spawnEvidence', ('could not create blood prop %s'):format(Config.Crime.blood.prop))
            return
        end

        PlaceObjectOnGroundProperly(prop)
        SetEntityAsNoLongerNeeded(prop)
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
        if not loadModel(model, ('buyer %s'):format(buyer.id)) then
            goto continue
        end

        local ped = CreatePed(4, model, buyer.coords.x, buyer.coords.y, buyer.coords.z, buyer.heading, true, false)
        SetModelAsNoLongerNeeded(model)
        if not ped or ped == 0 then
            logError(('buyer %s'):format(buyer.id), 'ped could not be created')
            goto continue
        end

        FreezeEntityPosition(ped, true)
        SetEntityInvincible(ped, true)
        SetBlockingOfNonTemporaryEvents(ped, true)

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
                    local response = requestResult('custom_organ_harvest:requestContract')
                    if not response then return end

                    local contract = response.contract
                    lib.notify({
                        title = 'New contract',
                        description = ('Need: %s (%s%%+, age ≤%s, %s)'):format(contract.organLabel, contract.minQuality, contract.maxAge, contract.bloodType),
                        type = 'success',
                    })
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
                    local info = requestResult('custom_organ_harvest:getMarketInfo', buyer.id)
                    if not info then return end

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
                        local sale = requestResult('custom_organ_harvest:sellOrgans', buyer.id)
                        if not sale then return end
                        lib.notify({ title = 'Sold', description = ('Earned $%s'):format(sale.total), type = 'success' })
                    end
                end
            }
        })

        ::continue::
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
                local response = requestResult('custom_organ_harvest:sedatePed', netId)
                stopAnim()
                if not response then return end

                SetPedToRagdoll(entity, 2000, 2000, 0, false, false, false)
                SetEntityHealth(entity, 0)
                sedatedPeds[entity] = true
                checkCrime('sedate', GetEntityCoords(entity))
                lib.notify({ title = 'Sedated', description = 'You can now inspect the body', type = 'success' })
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

            if not loadAnimDict(Config.Carry.animDict, 'pickup_ped') then
                lib.notify({ title = 'Pick up failed', description = 'The carry animation could not be loaded', type = 'error' })
                return
            end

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
                local response, err = requestResult('custom_organ_harvest:inspectPed', netId)
                stopAnim()

                if not response then
                    if err == 'no_organs' then
                        harvestedPeds[entity] = true
                    end
                    return
                end

                inspectedPeds[entity] = response.organ
                checkCrime('inspect', GetEntityCoords(entity))
                lib.notify({ title = 'Inspection complete', description = ('Found: %s'):format(response.organ.label), type = 'success' })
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
                local response, err = requestResult('custom_organ_harvest:extractOrgan', netId, weapon)
                stopAnim()

                if not response then
                    if err == 'no_organs' then
                        inspectedPeds[entity] = nil
                        harvestedPeds[entity] = true
                    elseif err == 'not_inspected' then
                        inspectedPeds[entity] = nil
                    end
                    return
                end

                local extracted = response.organ
                inspectedPeds[entity] = nil
                checkCrime('extract', GetEntityCoords(entity))
                local status = extracted.damaged and ' (damaged)' or ''
                lib.notify({
                    title = 'Organ extracted',
                    description = ('%s%s stored in cooler (quality: %s%%)'):format(extracted.label, status, extracted.quality),
                    type = extracted.damaged and 'warning' or 'success',
                })
            else
                stopAnim()
            end
        end
    }
})

-- Item exports
exports('useHackZero', function()
    local response = requestResult('custom_organ_harvest:useHackZero')
    if not response then return end
    lib.notify({ title = 'Hack success', description = ('You gained $%s and a market lead'):format(response.amount), type = 'success' })
end)

exports('useCooler', function()
    local info = requestResult('custom_organ_harvest:getCoolerInfo')
    if not info then return end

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
    local response = requestResult('custom_organ_harvest:refillCoolant')
    if not response then return end
    lib.notify({ title = 'Coolant added', type = 'success' })
end)

exports('openContracts', function()
    local contracts = requestServer('custom_organ_harvest:getContracts')
    if contracts == nil then
        notifyError('callback_failed', 'openContracts')
        return
    end

    if #contracts == 0 then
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
                local response = requestResult('custom_organ_harvest:completeContract', contract.id)
                if not response then return end
                lib.notify({
                    title = 'Contract completed',
                    description = ('Earned $%s and %s rep'):format(response.payout, response.reputation),
                    type = 'success',
                })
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
                    stopAnim()
                    lib.notify({ title = 'Body lost', description = 'The body no longer exists', type = 'error' })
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
                    lib.notify({ title = 'Body lost', description = 'The stored body no longer exists', type = 'error' })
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
