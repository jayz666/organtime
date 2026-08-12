local harness = require('spec.helpers.harness')

describe('server market', function()
    local function coolerWith(server, source, organs, extra)
        local metadata = extra or {}
        for _, entry in ipairs(organs) do
            entry.harvestedAt = entry.harvestedAt or server.now()
        end
        metadata.organs = organs
        metadata.lastUpdate = metadata.lastUpdate or server.now()
        metadata.coolantUntil = metadata.coolantUntil or 0
        return server.inventory:addSlot(source, 'transplant_cooler', metadata)
    end

    local function organ(fields)
        local base = {
            name = 'heart',
            label = 'Heart',
            quality = 100,
            bloodType = 'A+',
            age = 30,
        }
        for key, value in pairs(fields or {}) do base[key] = value end
        return base
    end

    describe('getMarketInfo', function()
        it('returns the generated market for a known buyer', function()
            local server = harness.newServer({ random = harness.minRandom() })

            local info = server.call('custom_organ_harvest:getMarketInfo', 1, 'hospital_buyer')

            assert.equals('Hospital Buyer', info.label)
            assert.equals(0.8, info.multiplier)
            assert.equals('heart', info.rareRequest)
            assert.equals('Heart', info.rareRequestLabel)
            assert.equals('A+', info.bloodType)
            assert.equals(#server.config.Organs, #info.demands)
            for _, demand in ipairs(info.demands) do
                assert.equals(server.config.Market.demandMin, demand.count)
                assert.is_string(demand.label)
            end
        end)

        it('omits rare requests and blood bonuses when the rolls fail', function()
            local server = harness.newServer({ random = harness.maxRandom() })

            local info = server.call('custom_organ_harvest:getMarketInfo', 1, 'black_market_buyer')

            assert.equals(1.4, info.multiplier)
            assert.is_nil(info.rareRequest)
            assert.is_nil(info.rareRequestLabel)
            assert.is_nil(info.bloodType)
        end)

        it('returns nil for an unknown buyer', function()
            local server = harness.newServer()
            assert.is_nil(server.call('custom_organ_harvest:getMarketInfo', 1, 'nope'))
        end)
    end)

    describe('sellOrgans', function()
        it('pays the multiplier, rare request and blood type bonuses', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            coolerWith(server, 1, { organ({}) })

            local total = server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer')

            -- 15000 * 0.8 multiplier * 1.5 rare request * 1.25 blood type
            assert.equals(22500, total)
            assert.same({ source = 1, account = 'cash', amount = 22500, reason = 'Organ sale to hospital_buyer' }, server.money[1])
        end)

        it('scales the payout by organ quality', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            coolerWith(server, 1, { organ({ quality = 50 }) })

            assert.equals(11250, server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
        end)

        it('skips spoiled organs and empties the cooler', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            local slot = coolerWith(server, 1, { organ({ spoiled = true }) })

            assert.equals(0, server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
            assert.same({}, slot.metadata.organs)
        end)

        it('decrements demand for every organ sold', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            coolerWith(server, 1, { organ({}), organ({}) })

            server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer')

            local info = server.call('custom_organ_harvest:getMarketInfo', 1, 'hospital_buyer')
            for _, demand in ipairs(info.demands) do
                if demand.name == 'heart' then
                    assert.equals(server.config.Market.demandMin - 2, demand.count)
                end
            end
        end)

        it('pays nothing once demand for the organ is exhausted', function()
            local server = harness.newServer({
                random = harness.minRandom(),
                configure = function(config)
                    config.Market.demandMin = 1
                    config.Market.demandMax = 1
                    config.Market.noDemandPrice = 0
                end,
            })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            local slot = coolerWith(server, 1, { organ({}) })
            server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer')

            slot.metadata.organs = { organ({ harvestedAt = server.now() }) }
            assert.equals(0, server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
        end)

        it('returns 0 for an empty cooler', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)
            coolerWith(server, 1, {})

            assert.equals(0, server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
        end)

        it('refuses to sell without a cooler', function()
            local server = harness.newServer({ random = harness.minRandom() })
            server.setPlayerCoords(1, server.config.Buyers[1].coords)

            assert.is_nil(server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
        end)

        it('refuses to sell to an unknown buyer', function()
            local server = harness.newServer({ random = harness.minRandom() })
            assert.is_nil(server.call('custom_organ_harvest:sellOrgans', 1, 'nope'))
        end)

        it('refuses to sell when the player is too far away', function()
            local server = harness.newServer({ random = harness.minRandom() })
            local coords = server.config.Buyers[1].coords
            server.setPlayerCoords(1, harness.vec3(coords.x + 25.0, coords.y, coords.z))
            coolerWith(server, 1, { organ({}) })

            assert.is_nil(server.call('custom_organ_harvest:sellOrgans', 1, 'hospital_buyer'))
            assert.equals(0, #server.money)
        end)
    end)

    describe('useHackZero', function()
        it('pays $500 when the item is consumed', function()
            local server = harness.newServer()
            server.inventory:setItem(1, 'hack_zero', 1)

            assert.is_true(server.call('custom_organ_harvest:useHackZero', 1))
            assert.same({ source = 1, account = 'cash', amount = 500, reason = 'Hack zero reward' }, server.money[1])
        end)

        it('fails without the item', function()
            local server = harness.newServer()

            assert.is_false(server.call('custom_organ_harvest:useHackZero', 1))
            assert.equals(0, #server.money)
        end)
    end)

    describe('consumeItem', function()
        it('removes the requested count', function()
            local server = harness.newServer()
            server.inventory:setItem(1, 'dry_ice', 3)

            assert.is_true(server.call('custom_organ_harvest:consumeItem', 1, 'dry_ice', 2))
            assert.equals(1, server.inventory.items[1].dry_ice)
        end)

        it('defaults to a single item and fails when the player has none', function()
            local server = harness.newServer()

            assert.is_false(server.call('custom_organ_harvest:consumeItem', 1, 'dry_ice'))
            assert.same({ source = 1, item = 'dry_ice', count = 1 }, server.inventory.removed[1])
        end)
    end)
end)
