local harness = require('spec.helpers.harness')

local PISTOL = 1001
local GRENADE = 1002
local KNIFE = 1003

local WEAPON_GROUPS = {
    [PISTOL] = harness.joaat('GROUP_PISTOL'),
    [GRENADE] = harness.joaat('GROUP_THROWN'),
    [KNIFE] = harness.joaat('GROUP_MELEE'),
}

--- Server with a player holding every medical tool and an empty cooler.
local function newHarvester(opts)
    opts = opts or {}
    local server = harness.newServer({
        random = opts.random or harness.minRandom(),
        weaponGroups = WEAPON_GROUPS,
        configure = opts.configure,
    })

    for item, count in pairs(opts.items or {
        magic_dust = 1,
        scalpel = 1,
        portable_scanner = 1,
        bonesaw = 1,
        surgical_kit = 1,
        preservation_solution = 1,
    }) do
        server.inventory:setItem(1, item, count)
    end

    if opts.cooler ~= false then
        server.cooler = server.inventory:addSlot(1, 'transplant_cooler', opts.coolerMetadata or { organs = {} })
    end

    return server
end

--- Sedate + inspect so `extractOrgan` has a pending inspection.
local function prepare(server, netId)
    assert.is_true(server.call('custom_organ_harvest:sedatePed', 1, netId))
    return server.call('custom_organ_harvest:inspectPed', 1, netId)
end

describe('server harvesting', function()
    describe('sedatePed', function()
        it('consumes magic dust the first time a ped is sedated', function()
            local server = newHarvester()

            assert.is_true(server.call('custom_organ_harvest:sedatePed', 1, 10))
            assert.same({ source = 1, item = 'magic_dust', count = 1 }, server.inventory.removed[1])
        end)

        it('does not consume more dust for an already sedated ped', function()
            local server = newHarvester()
            server.call('custom_organ_harvest:sedatePed', 1, 10)

            assert.is_true(server.call('custom_organ_harvest:sedatePed', 1, 10))
            assert.equals(1, #server.inventory.removed)
        end)

        it('fails without magic dust', function()
            local server = newHarvester({ items = {} })

            assert.is_false(server.call('custom_organ_harvest:sedatePed', 1, 10))
        end)

        it('only rolls rare organs onto the ped when the rarity check passes', function()
            local common = 0
            for _, organ in ipairs(harness.newServer().config.Organs) do
                if organ.rarity >= 1.0 then common = common + 1 end
            end

            local unlucky = newHarvester({ random = harness.maxRandom() })
            unlucky.call('custom_organ_harvest:sedatePed', 1, 10)
            local found = 0
            while unlucky.call('custom_organ_harvest:inspectPed', 1, 10) do
                found = found + 1
                unlucky.inventory:setItem(1, 'scalpel', 1)
                unlucky.env.math.random = harness.minRandom()
                assert.is_table(unlucky.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
                unlucky.inventory:setItem(1, 'bonesaw', 1)
                unlucky.inventory:setItem(1, 'surgical_kit', 1)
                unlucky.env.math.random = harness.maxRandom()
            end

            assert.equals(common, found)
        end)
    end)

    describe('inspectPed', function()
        it('returns an organ and consumes the scalpel', function()
            local server = newHarvester()

            local organ = prepare(server, 10)

            assert.equals('heart', organ.name)
            assert.equals(0, server.inventory.items[1].scalpel)
        end)

        it('requires a scalpel', function()
            local server = newHarvester({ items = { magic_dust = 1, portable_scanner = 1 } })
            server.call('custom_organ_harvest:sedatePed', 1, 10)

            assert.is_false(server.call('custom_organ_harvest:inspectPed', 1, 10))
        end)

        it('requires the portable scanner when configured', function()
            local server = newHarvester({ items = { magic_dust = 1, scalpel = 1 } })
            server.call('custom_organ_harvest:sedatePed', 1, 10)

            assert.is_false(server.call('custom_organ_harvest:inspectPed', 1, 10))
        end)

        it('skips the scanner check when it is not required', function()
            local server = newHarvester({
                items = { magic_dust = 1, scalpel = 1 },
                configure = function(config) config.MedicalEquipment.inspect.requireScanner = false end,
            })
            server.call('custom_organ_harvest:sedatePed', 1, 10)

            assert.is_table(server.call('custom_organ_harvest:inspectPed', 1, 10))
        end)

        it('fails for a ped that was never sedated', function()
            local server = newHarvester()

            assert.is_false(server.call('custom_organ_harvest:inspectPed', 1, 10))
        end)
    end)

    describe('extractOrgan', function()
        local function extract(server, netId, weapon)
            prepare(server, netId or 10)
            return server.call('custom_organ_harvest:extractOrgan', 1, netId or 10, weapon or 0)
        end

        it('stores the organ in the cooler with donor information', function()
            local server = newHarvester()

            local donor = extract(server)

            assert.equals('heart', donor.name)
            assert.equals('Heart', donor.label)
            assert.equals('A+', donor.bloodType)
            assert.equals(server.config.DonorInfo.ageMin, donor.age)
            assert.equals('Male', donor.sex)
            assert.equals(server.config.DonorInfo.causes.sedation, donor.causeOfDeath)
            assert.equals(server.now(), donor.harvestedAt)
            assert.equals(server.now() + server.config.Preservation.spoilMinutes * 60, donor.expiresAt)
            assert.equals('DONOR-1000', donor.donorId)
            assert.same({ donor }, server.cooler.metadata.organs)
            assert.matches('^COOL%d+$', server.cooler.metadata.BoxSerial)
        end)

        it('consumes the bonesaw, surgical kit and preservation solution', function()
            local server = newHarvester()

            extract(server)

            assert.equals(0, server.inventory.items[1].bonesaw)
            assert.equals(0, server.inventory.items[1].surgical_kit)
            assert.equals(0, server.inventory.items[1].preservation_solution)
        end)

        it('keeps the surgical kit when it is not consumable', function()
            local server = newHarvester({
                configure = function(config) config.MedicalEquipment.extract.consumeSurgicalKit = false end,
            })

            extract(server)

            assert.equals(1, server.inventory.items[1].surgical_kit)
        end)

        it('awards the tool quality bonuses', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 50
                    config.OrganQuality.baseMax = 50
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 0
                end,
            })

            -- 50 base + 10 surgical kit + 15 preservation solution
            assert.equals(75, extract(server).quality)
        end)

        it('applies the gunshot penalty', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 100
                    config.OrganQuality.baseMax = 100
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.gunshot = { min = 30, max = 30 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 0
                    config.MedicalEquipment.extract.qualityBonus = {}
                end,
            })

            local donor = extract(server, 10, PISTOL)

            assert.equals(70, donor.quality)
            assert.equals(server.config.DonorInfo.causes.gunshot, donor.causeOfDeath)
        end)

        it('applies the explosion penalty', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 100
                    config.OrganQuality.baseMax = 100
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.explosion = { min = 60, max = 60 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 0
                    config.MedicalEquipment.extract.qualityBonus = {}
                end,
            })

            local donor = extract(server, 10, GRENADE)

            assert.equals(40, donor.quality)
            assert.equals(server.config.DonorInfo.causes.explosion, donor.causeOfDeath)
        end)

        it('reports melee trauma for weapons outside the gun and explosive groups', function()
            local server = newHarvester()

            assert.equals(server.config.DonorInfo.causes.melee, extract(server, 10, KNIFE).causeOfDeath)
        end)

        it('applies extraction mistakes', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 100
                    config.OrganQuality.baseMax = 100
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.extractionMistake = { chance = 100, min = 25, max = 25 }
                    config.MedicalEquipment.extract.failChance = 0
                    config.MedicalEquipment.extract.qualityBonus = {}
                end,
            })

            assert.equals(75, extract(server).quality)
        end)

        it('marks the organ as damaged when the extraction fails', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 100
                    config.OrganQuality.baseMax = 100
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 100
                    config.MedicalEquipment.extract.failDamage = { min = 40, max = 40 }
                    config.MedicalEquipment.extract.qualityBonus = {}
                end,
            })

            local donor = extract(server)

            assert.is_true(donor.damaged)
            assert.equals(60, donor.quality)
        end)

        it('clamps quality between 1 and 100', function()
            local floored = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 10
                    config.OrganQuality.baseMax = 10
                    config.OrganQuality.gunshot = { min = 90, max = 90 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 0
                    config.MedicalEquipment.extract.qualityBonus = {}
                end,
            })
            assert.equals(1, extract(floored, 10, PISTOL).quality)

            local capped = newHarvester({
                configure = function(config)
                    config.OrganQuality.baseMin = 100
                    config.OrganQuality.baseMax = 100
                    config.OrganQuality.degradation = { min = 0, max = 0 }
                    config.OrganQuality.extractionMistake.chance = 0
                    config.MedicalEquipment.extract.failChance = 0
                end,
            })
            assert.equals(100, extract(capped).quality)
        end)

        it('returns full quality when the quality system is disabled', function()
            local server = newHarvester({
                configure = function(config)
                    config.OrganQuality.enabled = false
                    config.MedicalEquipment.extract.failChance = 0
                end,
            })

            assert.equals(100, extract(server).quality)
        end)

        it('requires a bonesaw', function()
            local server = newHarvester({ items = { magic_dust = 1, scalpel = 1, portable_scanner = 1, surgical_kit = 1 } })
            prepare(server, 10)

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
        end)

        it('requires the surgical kit when configured', function()
            local server = newHarvester({ items = { magic_dust = 1, scalpel = 1, portable_scanner = 1, bonesaw = 1 } })
            prepare(server, 10)

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
        end)

        it('requires a matching inspection', function()
            local server = newHarvester()
            server.call('custom_organ_harvest:sedatePed', 1, 10)

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
        end)

        it('rejects an inspection made on a different ped', function()
            local server = newHarvester()
            prepare(server, 10)

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 11, 0))
        end)

        it('drops the inspection when another player took the last organ', function()
            local server = newHarvester({
                configure = function(config)
                    config.Organs = { config.Organs[1] }
                end,
            })
            for item, count in pairs({ magic_dust = 1, scalpel = 1, portable_scanner = 1, bonesaw = 1, surgical_kit = 1 }) do
                server.inventory:setItem(2, item, count)
            end
            server.inventory:addSlot(2, 'transplant_cooler', { organs = {} })

            prepare(server, 10)
            assert.is_table(server.call('custom_organ_harvest:inspectPed', 2, 10))
            assert.is_table(server.call('custom_organ_harvest:extractOrgan', 2, 10, 0))

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
        end)

        it('drops the inspection when another player took that organ', function()
            local server = newHarvester({
                configure = function(config)
                    config.Organs = { config.Organs[1], config.Organs[2] }
                end,
            })
            for item, count in pairs({ scalpel = 1, portable_scanner = 1, bonesaw = 1, surgical_kit = 1 }) do
                server.inventory:setItem(2, item, count)
            end
            server.inventory:addSlot(2, 'transplant_cooler', { organs = {} })

            assert.equals('heart', prepare(server, 10).name)
            assert.equals('heart', server.call('custom_organ_harvest:inspectPed', 2, 10).name)
            assert.is_table(server.call('custom_organ_harvest:extractOrgan', 2, 10, 0))

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
            assert.equals(1, server.inventory.items[1].bonesaw)
        end)

        it('fails without a cooler', function()
            local server = newHarvester({ cooler = false })

            assert.is_false(extract(server))
        end)

        it('fails when the cooler is full', function()
            local full = {}
            for i = 1, 8 do full[i] = { name = 'liver', quality = 100 } end
            local server = newHarvester({ coolerMetadata = { organs = full } })

            assert.is_false(extract(server))
        end)

        it('picks a cooler that still has room', function()
            local server = newHarvester({ cooler = false })
            local full = {}
            for i = 1, 8 do full[i] = { name = 'liver', quality = 100 } end
            server.inventory:addSlot(1, 'transplant_cooler', { organs = full })
            local spare = server.inventory:addSlot(1, 'transplant_cooler', { organs = {} })

            assert.is_table(extract(server))
            assert.equals(1, #spare.metadata.organs)
        end)
    end)

    describe('playerDropped', function()
        it('clears the pending inspection so the organ cannot be extracted', function()
            local server = newHarvester()
            prepare(server, 10)

            server.trigger('playerDropped', 1)

            assert.is_false(server.call('custom_organ_harvest:extractOrgan', 1, 10, 0))
        end)
    end)
end)
