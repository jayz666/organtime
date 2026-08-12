local harness = require('spec.helpers.harness')

describe('server contracts', function()
    local function request(server, source)
        return server.call('custom_organ_harvest:requestContract', source or 1)
    end

    local function newCooler(server, organs)
        return server.inventory:addSlot(1, 'transplant_cooler', {
            organs = organs,
            lastUpdate = server.now(),
            coolantUntil = 0,
        })
    end

    describe('requestContract', function()
        it('generates the easiest contract on the lowest rolls', function()
            local server = harness.newServer({ random = harness.minRandom() })

            local contract = request(server)

            assert.equals('CNT100000', contract.id)
            assert.equals('heart', contract.organName)
            assert.equals('Heart', contract.organLabel)
            assert.equals('A+', contract.bloodType)
            assert.equals(70, contract.minQuality)
            assert.equals(25, contract.maxAge)
            -- +1 difficulty for the young donor requirement
            assert.equals(2, contract.difficulty)
            -- 15000 * 2.0 payout * 2 difficulty * 1.25 blood type
            assert.equals(75000, contract.payout)
            assert.equals(20, contract.reputation)
            assert.equals(server.now() + server.config.Contracts.timeLimit, contract.expiresAt)
        end)

        it('generates the hardest contract on the highest rolls', function()
            local server = harness.newServer({ random = harness.maxRandom() })

            local contract = request(server)

            assert.equals('corneas', contract.organName)
            assert.equals('O-', contract.bloodType)
            assert.equals(95, contract.minQuality)
            assert.equals(65, contract.maxAge)
            -- +1 for the quality bar, +1 for the negative rhesus blood type
            assert.equals(3, contract.difficulty)
            -- 5000 * 2.0 payout * 3 difficulty * 1.4 negative rhesus
            assert.equals(42000, contract.payout)
            assert.equals(30, contract.reputation)
        end)

        it('is rate limited by the request cooldown', function()
            local server = harness.newServer({ random = harness.minRandom() })
            assert.is_table(request(server))

            assert.is_nil(request(server))

            server.advance(server.config.Contracts.requestCooldown + 1)
            assert.is_table(request(server))
        end)

        it('stops handing out contracts at the active limit', function()
            local server = harness.newServer({ random = harness.minRandom() })

            for _ = 1, server.config.Contracts.maxActive do
                assert.is_table(request(server))
                server.advance(server.config.Contracts.requestCooldown + 1)
            end

            assert.is_nil(request(server))
            assert.equals(server.config.Contracts.maxActive, #server.call('custom_organ_harvest:getContracts', 1))
        end)

        it('frees a slot once a contract expires', function()
            local server = harness.newServer({ random = harness.minRandom() })
            for _ = 1, server.config.Contracts.maxActive do
                request(server)
                server.advance(server.config.Contracts.requestCooldown + 1)
            end

            server.advance(server.config.Contracts.timeLimit)

            assert.is_table(request(server))
            assert.equals(1, #server.call('custom_organ_harvest:getContracts', 1))
        end)

        it('tracks contracts per player', function()
            local server = harness.newServer({ random = harness.minRandom() })
            request(server, 1)

            assert.is_table(request(server, 2))
            assert.equals(1, #server.call('custom_organ_harvest:getContracts', 1))
            assert.equals(1, #server.call('custom_organ_harvest:getContracts', 2))
        end)

        it('returns nothing when contracts are disabled', function()
            local server = harness.newServer({
                random = harness.minRandom(),
                configure = function(config) config.Contracts.enabled = false end,
            })

            assert.is_nil(request(server))
        end)
    end)

    describe('getContracts', function()
        it('is empty for a player who never requested one', function()
            local server = harness.newServer()

            assert.same({}, server.call('custom_organ_harvest:getContracts', 1))
        end)

        it('prunes expired contracts', function()
            local server = harness.newServer({ random = harness.minRandom() })
            request(server)
            server.advance(server.config.Contracts.timeLimit + 1)

            assert.same({}, server.call('custom_organ_harvest:getContracts', 1))
        end)
    end)

    describe('completeContract', function()
        local function matchingOrgan(contract)
            return {
                name = contract.organName,
                label = contract.organLabel,
                quality = contract.minQuality,
                bloodType = contract.bloodType,
                age = contract.maxAge,
                harvestedAt = nil,
            }
        end

        local function setup(mutate)
            local server = harness.newServer({ random = harness.minRandom() })
            local contract = request(server)
            local organ = matchingOrgan(contract)
            organ.harvestedAt = server.now()
            if mutate then mutate(organ, contract) end
            local slot = newCooler(server, { organ })
            return server, contract, slot
        end

        it('pays out, awards reputation and removes the organ', function()
            local server, contract, slot = setup()

            assert.is_true(server.call('custom_organ_harvest:completeContract', 1, contract.id))
            assert.same({ source = 1, account = 'cash', amount = contract.payout, reason = 'Organ contract' }, server.money[1])
            assert.same({}, slot.metadata.organs)
            assert.same({}, server.call('custom_organ_harvest:getContracts', 1))
        end)

        it('rejects an unknown contract id', function()
            local server = setup()

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, 'CNT000000'))
        end)

        it('rejects and drops an expired contract', function()
            local server, contract = setup()
            server.advance(server.config.Contracts.timeLimit + 1)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
            assert.same({}, server.call('custom_organ_harvest:getContracts', 1))
        end)

        it('rejects a low quality organ', function()
            local server, contract = setup(function(organ) organ.quality = organ.quality - 1 end)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
            assert.equals(0, #server.money)
        end)

        it('rejects a donor who is too old', function()
            local server, contract = setup(function(organ) organ.age = organ.age + 1 end)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
        end)

        it('rejects the wrong blood type', function()
            local server, contract = setup(function(organ) organ.bloodType = 'B-' end)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
        end)

        it('rejects the wrong organ', function()
            local server, contract = setup(function(organ) organ.name = 'pancreas' end)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
        end)

        it('rejects a delivery without a cooler', function()
            local server = harness.newServer({ random = harness.minRandom() })
            local contract = request(server)

            assert.is_false(server.call('custom_organ_harvest:completeContract', 1, contract.id))
        end)
    end)
end)
