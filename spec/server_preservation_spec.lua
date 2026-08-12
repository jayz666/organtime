local harness = require('spec.helpers.harness')

describe('server preservation', function()
    local function newCooler(server, organs, extra)
        local metadata = extra or {}
        metadata.organs = organs
        metadata.lastUpdate = metadata.lastUpdate or server.now()
        return server.inventory:addSlot(1, 'transplant_cooler', metadata)
    end

    local function organ(quality, harvestedAt)
        return { name = 'heart', label = 'Heart', quality = quality or 100, harvestedAt = harvestedAt }
    end

    describe('getCoolerInfo', function()
        it('reports an empty cooler and initialises its metadata', function()
            local server = harness.newServer()
            local slot = newCooler(server, {}, { lastUpdate = nil })

            local info = server.call('custom_organ_harvest:getCoolerInfo', 1)

            assert.same({}, info.organs)
            assert.equals(0, info.coolantUntil)
            assert.equals(server.now(), info.lastUpdate)
            assert.equals(server.now(), slot.metadata.lastUpdate)
        end)

        it('returns false without a cooler', function()
            local server = harness.newServer()

            assert.is_false(server.call('custom_organ_harvest:getCoolerInfo', 1))
        end)

        it('degrades quality by the configured rate per minute', function()
            local server = harness.newServer()
            newCooler(server, { organ(100, server.now()) })
            server.advance(600) -- 10 minutes at 1.0 per minute

            local info = server.call('custom_organ_harvest:getCoolerInfo', 1)

            assert.equals(90, info.organs[1].quality)
            assert.is_nil(info.organs[1].spoiled)
        end)

        it('degrades slower while the cooler is refrigerated', function()
            local server = harness.newServer()
            newCooler(server, { organ(100, server.now()) }, { coolantUntil = server.now() + 3600 })
            server.advance(600) -- 10 minutes * 1.0 * 0.2 refrigerated factor

            assert.equals(98, server.call('custom_organ_harvest:getCoolerInfo', 1).organs[1].quality)
        end)

        it('spoils organs held past the spoil timer', function()
            local server = harness.newServer()
            newCooler(server, { organ(100, server.now()) })
            server.advance(server.config.Preservation.spoilMinutes * 60 + 1)

            local stored = server.call('custom_organ_harvest:getCoolerInfo', 1).organs[1]

            assert.is_true(stored.spoiled)
            assert.equals(server.config.Preservation.spoilQuality, stored.quality)
        end)

        it('spoils organs whose quality decays to the spoil threshold', function()
            local server = harness.newServer({
                configure = function(config) config.Preservation.qualityLossPerMinute = 20.0 end,
            })
            newCooler(server, { organ(50, server.now()) })
            server.advance(180) -- 3 minutes * 20 per minute

            local stored = server.call('custom_organ_harvest:getCoolerInfo', 1).organs[1]

            assert.is_true(stored.spoiled)
            assert.equals(server.config.Preservation.spoilQuality, stored.quality)
        end)

        it('ignores a clock that moved backwards', function()
            local server = harness.newServer()
            newCooler(server, { organ(100, server.now()) }, { lastUpdate = server.now() + 600 })

            assert.equals(100, server.call('custom_organ_harvest:getCoolerInfo', 1).organs[1].quality)
        end)
    end)

    describe('refillCoolant', function()
        it('extends cooling and consumes the dry ice', function()
            local server = harness.newServer()
            local slot = newCooler(server, {})
            server.inventory:setItem(1, 'dry_ice', 1)

            assert.is_true(server.call('custom_organ_harvest:refillCoolant', 1))
            assert.equals(server.now() + server.config.Preservation.coolantMinutes * 60, slot.metadata.coolantUntil)
            assert.equals(0, server.inventory.items[1].dry_ice)
        end)

        it('stacks on top of the remaining cooling time', function()
            local server = harness.newServer()
            local slot = newCooler(server, {}, { coolantUntil = server.now() + 300 })
            server.inventory:setItem(1, 'dry_ice', 1)

            server.call('custom_organ_harvest:refillCoolant', 1)

            assert.equals(server.now() + 300 + 600, slot.metadata.coolantUntil)
        end)

        it('caps the stacked cooling time', function()
            local server = harness.newServer()
            local slot = newCooler(server, {}, { coolantUntil = server.now() + 3500 })
            server.inventory:setItem(1, 'dry_ice', 1)

            server.call('custom_organ_harvest:refillCoolant', 1)

            assert.equals(server.now() + server.config.Preservation.coolantMaxStack * 60, slot.metadata.coolantUntil)
        end)

        it('restarts from now when the previous coolant expired', function()
            local server = harness.newServer()
            local slot = newCooler(server, {}, { coolantUntil = server.now() - 600 })
            server.inventory:setItem(1, 'dry_ice', 1)

            server.call('custom_organ_harvest:refillCoolant', 1)

            assert.equals(server.now() + 600, slot.metadata.coolantUntil)
        end)

        it('fails without dry ice', function()
            local server = harness.newServer()
            newCooler(server, {})

            assert.is_false(server.call('custom_organ_harvest:refillCoolant', 1))
        end)

        it('fails without a cooler', function()
            local server = harness.newServer()
            server.inventory:setItem(1, 'dry_ice', 1)

            assert.is_false(server.call('custom_organ_harvest:refillCoolant', 1))
            assert.equals(1, server.inventory.items[1].dry_ice)
        end)
    end)
end)
