local harness = require('spec.helpers.harness')

local ORIGIN = harness.vec3(0.0, 0.0, 0.0)
local FAR = harness.vec3(500.0, 500.0, 20.0)

describe('client', function()
    local function newClient(opts)
        opts = opts or {}
        opts.callbacks = opts.callbacks or {}
        local client = harness.newClient(opts)
        client.addEntity('player_ped', { coords = opts.playerCoords or FAR })
        return client
    end

    local function lastCall(client, name)
        for i = #client.calls, 1, -1 do
            if client.calls[i].name == name then return client.calls[i] end
        end
        return nil
    end

    local function lastNotification(client)
        return client.notifications[#client.notifications]
    end

    local function sedate(client, entity)
        client.addEntity(entity, { coords = FAR })
        client.setCallback('custom_organ_harvest:sedatePed', true)
        client.target('globalPed', 'sedate_ped').onSelect({ entity = entity })
    end

    describe('ox_target registration', function()
        it('registers every global ped option', function()
            local client = newClient()

            for _, name in ipairs({ 'sedate_ped', 'pickup_ped', 'inspect_ped', 'extract_ped' }) do
                assert.is_table(client.target('globalPed', name))
            end
            assert.is_table(client.target('globalVehicle', 'body_trunk'))
        end)

        it('registers the drop keybind from the config', function()
            local client = newClient()

            assert.equals(client.config.Carry.dropKey, client.keybinds.drop_body.defaultKey)
        end)

        it('registers the item exports', function()
            local client = newClient()

            for _, name in ipairs({ 'useHackZero', 'useCooler', 'refillCoolant', 'openContracts' }) do
                assert.is_function(client.exports[name])
            end
        end)
    end)

    describe('buyer NPCs', function()
        it('spawns a ped, blip and target options per buyer', function()
            local client = newClient()

            client.runThreads()

            assert.equals(#client.config.Buyers, #client.natives.SetBlipSprite)
            assert.equals(#client.config.Buyers * 3, #client.targets.localEntity)
            assert.equals('request_contract_hospital_buyer', client.targets.localEntity[1].option.name)
        end)

        local function buyerOption(client, name)
            client.runThreads()
            for _, entry in ipairs(client.targets.localEntity) do
                if entry.option.name == name then return entry.option end
            end
            return nil
        end

        it('notifies the player about a new contract', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:requestContract', {
                organLabel = 'Heart', minQuality = 80, maxAge = 40, bloodType = 'O-',
            })

            buyerOption(client, 'request_contract_hospital_buyer').onSelect()

            assert.equals('New contract', lastNotification(client).title)
        end)

        it('notifies the player when no contract is available', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:requestContract', nil)

            buyerOption(client, 'request_contract_hospital_buyer').onSelect()

            assert.equals('No contract', lastNotification(client).title)
            assert.equals('error', lastNotification(client).type)
        end)

        it('opens the contract list from the buyer', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getContracts', {})

            buyerOption(client, 'view_contracts_hospital_buyer').onSelect()

            assert.equals('No active contracts', lastNotification(client).title)
        end)

        it('shows the market breakdown before selling', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getMarketInfo', {
                label = 'Hospital Buyer',
                multiplier = 1.25,
                rareRequest = 'heart',
                rareRequestLabel = 'Heart',
                rareRequestBonus = 1.5,
                bloodType = 'O-',
                bloodTypeBonus = 1.25,
                demands = { { name = 'heart', label = 'Heart', count = 3 } },
            })
            client.setCallback('custom_organ_harvest:sellOrgans', 4200)

            buyerOption(client, 'sell_organs_hospital_buyer').onSelect()

            local dialog = client.alertResults[1]
            assert.equals('Hospital Buyer', dialog.header)
            assert.matches('Price multiplier: 1.25x', dialog.content, 1, true)
            assert.matches('Rare request: Heart', dialog.content, 1, true)
            assert.matches('Blood type bonus: O%-', dialog.content)
            assert.matches('  Heart: 3 left', dialog.content, 1, true)
            assert.equals('Sold', lastNotification(client).title)
        end)

        it('reports an empty sale', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getMarketInfo', { label = 'Buyer', multiplier = 1.0, demands = {} })
            client.setCallback('custom_organ_harvest:sellOrgans', 0)

            buyerOption(client, 'sell_organs_hospital_buyer').onSelect()

            assert.equals('No sale', lastNotification(client).title)
        end)

        it('reports a failed sale', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getMarketInfo', { label = 'Buyer', multiplier = 1.0, demands = {} })
            client.setCallback('custom_organ_harvest:sellOrgans', nil)

            buyerOption(client, 'sell_organs_hospital_buyer').onSelect()

            assert.equals('Sale failed', lastNotification(client).title)
        end)

        it('does not sell when the dialog is cancelled', function()
            local client = newClient({ alertDialog = false })
            client.setCallback('custom_organ_harvest:getMarketInfo', { label = 'Buyer', multiplier = 1.0, demands = {} })

            buyerOption(client, 'sell_organs_hospital_buyer').onSelect()

            assert.is_nil(lastCall(client, 'custom_organ_harvest:sellOrgans'))
        end)

        it('notifies when the market is unavailable', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getMarketInfo', nil)

            buyerOption(client, 'sell_organs_hospital_buyer').onSelect()

            assert.equals('Market unavailable', lastNotification(client).title)
            assert.equals(0, #client.alertResults)
        end)
    end)

    describe('crime reporting', function()
        it('counts nearby living non-player peds as witnesses', function()
            local client = newClient({ pool = { 'ped_near', 'ped_far', 'ped_dead', 'ped_player', 'player_ped' } })
            client.addEntity('ped_near', { coords = ORIGIN })
            client.addEntity('ped_far', { coords = harness.vec3(0.0, 100.0, 0.0) })
            client.addEntity('ped_dead', { coords = ORIGIN, dead = true })
            client.addEntity('ped_player', { coords = ORIGIN, player = true })
            client.addEntity('target', { coords = ORIGIN })
            client.setCallback('custom_organ_harvest:sedatePed', true)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            local call = lastCall(client, 'custom_organ_harvest:crimeCheck')
            assert.equals('sedate', call.args[1])
            assert.equals(1, call.args[3].witnesses)
        end)

        it('flags actions inside CCTV range', function()
            local client = newClient()
            client.addEntity('target', { coords = client.config.Crime.cctv.cameras[1] })
            client.setCallback('custom_organ_harvest:sedatePed', true)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.is_true(lastCall(client, 'custom_organ_harvest:crimeCheck').args[3].cctv)
        end)

        it('does not flag actions away from cameras', function()
            local client = newClient()
            client.addEntity('target', { coords = FAR })
            client.setCallback('custom_organ_harvest:sedatePed', true)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.is_false(lastCall(client, 'custom_organ_harvest:crimeCheck').args[3].cctv)
        end)

        it('ignores cameras when CCTV is disabled', function()
            local client = newClient({
                configure = function(config) config.Crime.cctv.enabled = false end,
            })
            client.addEntity('target', { coords = client.config.Crime.cctv.cameras[1] })
            client.setCallback('custom_organ_harvest:sedatePed', true)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.is_false(lastCall(client, 'custom_organ_harvest:crimeCheck').args[3].cctv)
        end)

        it('notifies the player when the police were alerted', function()
            local client = newClient()
            client.addEntity('target', { coords = FAR })
            client.setCallback('custom_organ_harvest:sedatePed', true)
            client.setCallback('custom_organ_harvest:crimeCheck', true)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.equals('Reported!', client.notifications[1].title)
        end)
    end)

    describe('sedate_ped', function()
        it('can only target living non-player peds that are not sedated yet', function()
            local client = newClient()
            local option = client.target('globalPed', 'sedate_ped')
            client.addEntity('target', { coords = FAR })
            client.addEntity('corpse', { coords = FAR, dead = true })
            client.addEntity('player', { coords = FAR, player = true })

            assert.is_true(option.canInteract('target'))
            assert.is_false(option.canInteract('corpse'))
            assert.is_false(option.canInteract('player'))

            sedate(client, 'target')
            assert.is_false(option.canInteract('target'))
        end)

        it('kills the ped and confirms the sedation', function()
            local client = newClient()

            sedate(client, 'target')

            assert.same({ 'target', 0 }, client.natives.SetEntityHealth[1])
            assert.equals(1, #client.natives.SetPedToRagdoll)
            assert.equals('Sedated', lastNotification(client).title)
        end)

        it('reports a missing sedative', function()
            local client = newClient()
            client.addEntity('target', { coords = FAR })
            client.setCallback('custom_organ_harvest:sedatePed', false)

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.equals('Sedation failed', lastNotification(client).title)
            assert.equals(0, #client.natives.SetEntityHealth)
        end)

        it('does nothing when the progress bar is cancelled', function()
            local client = newClient({ progressBar = false })
            client.addEntity('target', { coords = FAR })

            client.target('globalPed', 'sedate_ped').onSelect({ entity = 'target' })

            assert.equals(0, #client.notifications)
            assert.is_nil(lastCall(client, 'custom_organ_harvest:sedatePed'))
        end)
    end)

    describe('inspect_ped', function()
        local function inspect(client, organ)
            sedate(client, 'target')
            client.setCallback('custom_organ_harvest:inspectPed', organ)
            client.target('globalPed', 'inspect_ped').onSelect({ entity = 'target' })
        end

        it('requires a sedated ped', function()
            local client = newClient()
            client.addEntity('target', { coords = FAR })

            assert.is_false(client.target('globalPed', 'inspect_ped').canInteract('target'))
            sedate(client, 'target')
            assert.is_true(client.target('globalPed', 'inspect_ped').canInteract('target'))
        end)

        it('stores the inspected organ and unlocks extraction', function()
            local client = newClient()

            inspect(client, { name = 'heart', label = 'Heart', time = 1234 })

            assert.equals('Inspection complete', lastNotification(client).title)
            assert.is_true(client.target('globalPed', 'extract_ped').canInteract('target'))
            assert.is_false(client.target('globalPed', 'inspect_ped').canInteract('target'))
        end)

        it('marks a fully harvested body', function()
            local client = newClient()

            inspect(client, false)

            assert.equals('No organs left', lastNotification(client).title)
            assert.is_false(client.target('globalPed', 'pickup_ped').canInteract('target'))
        end)

        it('does nothing when cancelled', function()
            local client = newClient({ progressBar = false })
            sedate(client, 'target')

            client.target('globalPed', 'inspect_ped').onSelect({ entity = 'target' })

            assert.is_nil(lastCall(client, 'custom_organ_harvest:inspectPed'))
        end)
    end)

    describe('extract_ped', function()
        local function inspected(client, organ)
            sedate(client, 'target')
            client.setCallback('custom_organ_harvest:inspectPed', organ or { name = 'heart', label = 'Heart', time = 1234 })
            client.target('globalPed', 'inspect_ped').onSelect({ entity = 'target' })
            return client.target('globalPed', 'extract_ped')
        end

        it('uses the organ extraction time and the ped cause of death', function()
            local client = newClient()
            local option = inspected(client)
            client.entities.target.causeOfDeath = 4242
            client.setCallback('custom_organ_harvest:extractOrgan', { label = 'Heart', quality = 80 })

            option.onSelect({ entity = 'target' })

            assert.equals(1234, client.progressResults[#client.progressResults].duration)
            assert.equals(4242, lastCall(client, 'custom_organ_harvest:extractOrgan').args[2])
            assert.equals('Organ extracted', lastNotification(client).title)
            assert.equals('success', lastNotification(client).type)
        end)

        it('falls back to the configured duration and a zero weapon hash', function()
            local client = newClient()
            local option = inspected(client, { name = 'liver', label = 'Liver' })
            client.setCallback('custom_organ_harvest:extractOrgan', { label = 'Liver', quality = 50 })

            option.onSelect({ entity = 'target' })

            assert.equals(client.config.ExtractDuration, client.progressResults[#client.progressResults].duration)
            assert.equals(0, lastCall(client, 'custom_organ_harvest:extractOrgan').args[2])
        end)

        it('warns about a damaged organ', function()
            local client = newClient()
            local option = inspected(client)
            client.setCallback('custom_organ_harvest:extractOrgan', { label = 'Heart', quality = 20, damaged = true })

            option.onSelect({ entity = 'target' })

            assert.equals('warning', lastNotification(client).type)
            assert.matches('damaged', lastNotification(client).description, 1, true)
        end)

        it('reports a missing cooler', function()
            local client = newClient()
            local option = inspected(client)
            client.setCallback('custom_organ_harvest:extractOrgan', false)

            option.onSelect({ entity = 'target' })

            assert.equals('No room', lastNotification(client).title)
            -- the inspection is kept so the player can retry
            assert.is_true(option.canInteract('target'))
        end)

        it('keeps the inspection when the extraction is cancelled', function()
            local client = newClient({
                progressBar = function(data) return data.label ~= 'Extracting organ...' end,
            })
            local option = inspected(client)

            option.onSelect({ entity = 'target' })

            assert.is_nil(lastCall(client, 'custom_organ_harvest:extractOrgan'))
            assert.is_true(option.canInteract('target'))
        end)

        it('needs an inspection first', function()
            local client = newClient()
            client.addEntity('target', { coords = FAR })

            assert.is_false(client.target('globalPed', 'extract_ped').canInteract('target'))
            client.target('globalPed', 'extract_ped').onSelect({ entity = 'target' })
            assert.is_nil(lastCall(client, 'custom_organ_harvest:extractOrgan'))
        end)
    end)

    describe('carrying bodies', function()
        local function carry(client)
            sedate(client, 'target')
            client.target('globalPed', 'pickup_ped').onSelect({ entity = 'target' })
        end

        it('attaches the body and reports the crime', function()
            local client = newClient()

            carry(client)

            assert.equals(1, #client.natives.AttachEntityToEntity)
            assert.equals('carry', lastCall(client, 'custom_organ_harvest:crimeCheck').args[1])
            assert.equals('Body picked up', lastNotification(client).title)
        end)

        it('only carries one body at a time', function()
            local client = newClient()
            carry(client)
            sedate(client, 'other')

            client.target('globalPed', 'pickup_ped').onSelect({ entity = 'other' })

            assert.equals(1, #client.natives.AttachEntityToEntity)
        end)

        it('drops the body on the keybind', function()
            local client = newClient()
            carry(client)

            client.keybinds.drop_body.onPressed()

            assert.equals(1, #client.natives.DetachEntity)
            assert.equals('drop', lastCall(client, 'custom_organ_harvest:crimeCheck').args[1])
            assert.equals('Body dropped', lastNotification(client).title)
        end)

        it('ignores the keybind when nothing is carried', function()
            local client = newClient()

            client.keybinds.drop_body.onPressed()

            assert.equals(0, #client.natives.DetachEntity)
        end)

        it('clears a carried body that no longer exists', function()
            local client = newClient()
            carry(client)
            client.entities.target.exists = false

            client.keybinds.drop_body.onPressed()

            assert.equals(0, #client.natives.DetachEntity)
            assert.not_equals('Body dropped', lastNotification(client).title)
            -- the carry state is cleared, so pressing again is a no-op
            client.keybinds.drop_body.onPressed()
            assert.equals(0, #client.natives.DetachEntity)
        end)
    end)

    describe('vehicle trunk', function()
        local function trunk(client)
            client.addEntity('vehicle', { coords = ORIGIN })
            return client.target('globalVehicle', 'body_trunk')
        end

        local function carry(client)
            sedate(client, 'target')
            client.target('globalPed', 'pickup_ped').onSelect({ entity = 'target' })
        end

        it('stores a carried body and takes it back out', function()
            local client = newClient()
            carry(client)
            local option = trunk(client)

            option.onSelect({ entity = 'vehicle' })
            assert.equals('Body stored', lastNotification(client).title)

            option.onSelect({ entity = 'vehicle' })
            assert.equals('Body removed', lastNotification(client).title)

            option.onSelect({ entity = 'vehicle' })
            assert.equals('No body', lastNotification(client).title)
        end)

        it('drops the reference when the carried body vanished', function()
            local client = newClient()
            carry(client)
            local option = trunk(client)
            client.entities.target.exists = false

            option.onSelect({ entity = 'vehicle' })

            assert.equals(0, #client.natives.SetEntityVisible)
        end)

        it('drops the reference when a stored body vanished', function()
            local client = newClient()
            carry(client)
            local option = trunk(client)
            option.onSelect({ entity = 'vehicle' })
            client.entities.target.exists = false

            option.onSelect({ entity = 'vehicle' })

            option.onSelect({ entity = 'vehicle' })
            assert.equals('No body', lastNotification(client).title)
        end)
    end)

    describe('useCooler', function()
        it('lists stored organs with their donor information', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getCoolerInfo', {
                coolantUntil = 0,
                organs = {
                    {
                        label = 'Heart', quality = 91, bloodType = 'O-', age = 32, sex = 'Male',
                        causeOfDeath = 'Chemical sedation', harvestedAt = 1700000000,
                        expiresAt = 1700001800, donorId = 'DONOR-1234',
                    },
                },
            })

            client.exports.useCooler()

            local context = client.contexts.custom_organ_harvest_cooler
            assert.equals('No active cooling - organs will spoil faster', context.options[1].description)
            assert.equals('Heart - Quality: 91%', context.options[2].title)
            assert.matches('DONOR%-1234', context.options[2].description)
            assert.same({ 'custom_organ_harvest_cooler' }, client.shownContexts)
        end)

        it('shows the remaining cooling time', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getCoolerInfo', {
                coolantUntil = client.now() + 600,
                organs = {},
            })

            client.exports.useCooler()

            local context = client.contexts.custom_organ_harvest_cooler
            assert.matches('Coolant active: ~10 min remaining', context.options[1].description, 1, true)
            assert.equals('Empty', context.options[2].title)
        end)

        it('marks spoiled organs and tolerates missing donor fields', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getCoolerInfo', {
                coolantUntil = 0,
                organs = { { name = 'liver', spoiled = true } },
            })

            client.exports.useCooler()

            local option = client.contexts.custom_organ_harvest_cooler.options[2]
            assert.equals('liver - SPOILED', option.title)
            assert.equals('fa-solid fa-trash', option.icon)
            assert.matches('Blood: %?', option.description)
        end)

        it('notifies when the player has no cooler', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getCoolerInfo', false)

            client.exports.useCooler()

            assert.equals('No cooler', lastNotification(client).title)
            assert.is_nil(client.contexts.custom_organ_harvest_cooler)
        end)
    end)

    describe('openContracts', function()
        local contract = {
            id = 'CNT123456', organLabel = 'Heart', minQuality = 80, maxAge = 40,
            bloodType = 'O-', difficulty = 3, payout = 42000, reputation = 30,
            expiresAt = 1700001800,
        }

        it('lists the active contracts', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getContracts', { contract })

            client.exports.openContracts()

            local option = client.contexts.custom_organ_harvest_contracts.options[1]
            assert.matches('Heart', option.title, 1, true)
            assert.matches('Payout $42000', option.description, 1, true)
            assert.same({ 'custom_organ_harvest_contracts' }, client.shownContexts)
        end)

        it('completes a contract from the list', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getContracts', { contract })
            client.setCallback('custom_organ_harvest:completeContract', true)
            client.exports.openContracts()

            client.contexts.custom_organ_harvest_contracts.options[1].onSelect()

            assert.equals('CNT123456', lastCall(client, 'custom_organ_harvest:completeContract').args[1])
            assert.equals('Contract completed', lastNotification(client).title)
        end)

        it('reports a contract that cannot be completed', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getContracts', { contract })
            client.setCallback('custom_organ_harvest:completeContract', false)
            client.exports.openContracts()

            client.contexts.custom_organ_harvest_contracts.options[1].onSelect()

            assert.equals('Contract not completed', lastNotification(client).title)
        end)

        it('notifies when there are no contracts', function()
            local client = newClient()
            client.setCallback('custom_organ_harvest:getContracts', {})

            client.exports.openContracts()

            assert.equals('No active contracts', lastNotification(client).title)
            assert.is_nil(client.contexts.custom_organ_harvest_contracts)
        end)
    end)

    describe('item exports', function()
        it('reports the hack zero result', function()
            local client = newClient()

            client.setCallback('custom_organ_harvest:useHackZero', true)
            client.exports.useHackZero()
            assert.equals('Hack success', lastNotification(client).title)

            client.setCallback('custom_organ_harvest:useHackZero', false)
            client.exports.useHackZero()
            assert.equals('Hack failed', lastNotification(client).title)
        end)

        it('reports the coolant refill result', function()
            local client = newClient()

            client.setCallback('custom_organ_harvest:refillCoolant', true)
            client.exports.refillCoolant()
            assert.equals('Coolant added', lastNotification(client).title)

            client.setCallback('custom_organ_harvest:refillCoolant', false)
            client.exports.refillCoolant()
            assert.equals('No coolant or cooler', lastNotification(client).title)
        end)
    end)

    describe('spawnEvidence', function()
        it('places a blood prop on the ground', function()
            local client = newClient()

            client.netEvents['custom_organ_harvest:client:spawnEvidence'](ORIGIN, 'blood')

            assert.equals(1, #client.natives.PlaceObjectOnGroundProperly)
            assert.equals(1, #client.natives.SetEntityAsNoLongerNeeded)
        end)

        it('ignores unknown evidence types', function()
            local client = newClient()

            client.netEvents['custom_organ_harvest:client:spawnEvidence'](ORIGIN, 'shell_casing')

            assert.equals(0, #client.natives.PlaceObjectOnGroundProperly)
        end)
    end)
end)
