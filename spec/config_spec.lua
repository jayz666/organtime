local harness = require('spec.helpers.harness')

--- Guards on the values the gameplay code indexes without checking.
describe('config', function()
    local config = harness.newServer().config

    it('defines every item the scripts consume', function()
        for _, item in pairs(config.Items) do
            assert.is_string(item)
        end
        assert.is_string(config.MedicalEquipment.surgicalKit)
        assert.is_string(config.MedicalEquipment.preservationSolution)
        assert.is_string(config.MedicalEquipment.portableScanner)
        assert.is_string(config.Preservation.coolantItem)
    end)

    it('gives every organ a name, label, price, time and rarity', function()
        local seen = {}
        for _, organ in ipairs(config.Organs) do
            assert.is_string(organ.name)
            assert.is_string(organ.label)
            assert.is_true(organ.price > 0)
            assert.is_true(organ.time > 0)
            assert.is_true(organ.rarity > 0 and organ.rarity <= 1.0)
            assert.is_nil(seen[organ.name], 'duplicate organ: ' .. organ.name)
            seen[organ.name] = true
        end
    end)

    it('gives every buyer a unique id, coords and blip', function()
        local seen = {}
        for _, buyer in ipairs(config.Buyers) do
            assert.is_nil(seen[buyer.id], 'duplicate buyer: ' .. tostring(buyer.id))
            seen[buyer.id] = true
            assert.is_string(buyer.label)
            assert.is_string(buyer.model)
            assert.is_number(buyer.coords.x)
            assert.is_number(buyer.heading)
            assert.is_string(buyer.blip.label)
        end
    end)

    it('keeps the market ranges ordered', function()
        assert.is_true(config.Market.demandMin <= config.Market.demandMax)
        assert.is_true(config.Market.priceMultiplierMin <= config.Market.priceMultiplierMax)
        assert.is_true(config.Market.rareRequestChance >= 0 and config.Market.rareRequestChance <= 100)
        assert.is_true(config.Market.bloodTypeChance >= 0 and config.Market.bloodTypeChance <= 100)
    end)

    it('keeps every quality range ordered', function()
        for _, key in ipairs({ 'degradation', 'gunshot', 'explosion', 'extractionMistake' }) do
            local range = config.OrganQuality[key]
            assert.is_true(range.min <= range.max, key .. ' range is inverted')
        end
        assert.is_true(config.OrganQuality.baseMin <= config.OrganQuality.baseMax)
        assert.is_true(config.MedicalEquipment.extract.failDamage.min <= config.MedicalEquipment.extract.failDamage.max)
        assert.is_true(config.DonorInfo.ageMin <= config.DonorInfo.ageMax)
    end)

    it('defines a chance for every crime action used by the client', function()
        for _, action in ipairs({ 'sedate', 'inspect', 'extract', 'carry', 'drop' }) do
            assert.is_number(config.Crime.actionChance[action])
        end
    end)

    it('uses a supported dispatch mode', function()
        assert.is_true(config.Crime.dispatch == 'custom'
            or config.Crime.dispatch == 'qbx_police'
            or config.Crime.dispatch == 'none')
    end)

    it('defines a cause of death for every weapon class', function()
        for _, cause in ipairs({ 'sedation', 'gunshot', 'explosion', 'melee' }) do
            assert.is_string(config.DonorInfo.causes[cause])
        end
    end)

    it('lists blood types and sexes for donor generation', function()
        assert.is_true(#config.DonorInfo.bloodTypes > 0)
        assert.is_true(#config.DonorInfo.sexes > 0)
        for _, bloodType in ipairs(config.DonorInfo.bloodTypes) do
            assert.matches('^%u+[%+%-]$', bloodType)
        end
    end)

    it('keeps coolant stacking below the cap', function()
        assert.is_true(config.Preservation.coolantMinutes <= config.Preservation.coolantMaxStack)
        assert.is_true(config.Preservation.refrigeratedLossFactor < 1.0)
    end)
end)
