local harness = require('spec.helpers.harness')

local COORDS = harness.vec3(100.0, 200.0, 30.0)

--- `crimeCheck` rolls in a fixed order: blood, fingerprints, police alert (and
--- body discovery inside the scheduled timeout).  The helpers below feed those
--- rolls explicitly so the outcome of each branch is deterministic.
local function noEvidence(alertRoll)
    return harness.queueRandom({ 100, 100, alertRoll })
end

describe('server crime', function()
    local function crimeCheck(server, action, extras)
        return server.call('custom_organ_harvest:crimeCheck', 1, action, COORDS, extras)
    end

    it('alerts the police and dispatches a client event', function()
        local server = harness.newServer()
        server.setRandom(noEvidence(1))

        assert.is_true(crimeCheck(server, 'extract'))

        local event = server.clientEvents[1]
        assert.equals(server.config.Crime.dispatchEvent, event.name)
        assert.equals(-1, event.target)
        assert.equals('Organ harvesting extract reported', event.args[3])
    end)

    it('does not alert when the roll is above the chance', function()
        local server = harness.newServer()
        server.setRandom(noEvidence(100))

        assert.is_false(crimeCheck(server, 'inspect'))
        assert.equals(0, #server.clientEvents)
    end)

    it('accumulates risk on every failed roll until the alert fires', function()
        local server = harness.newServer()
        -- 'drop' has a 5% base chance, +10 risk per failed check.
        server.setRandom(harness.queueRandom({ 100, 100, 100, 100, 100, 100, 100, 100, 15 }))

        assert.is_false(crimeCheck(server, 'drop'))
        assert.is_false(crimeCheck(server, 'drop'))
        assert.is_true(crimeCheck(server, 'drop'))
    end)

    it('resets accumulated risk after an alert', function()
        local server = harness.newServer({
            configure = function(config) config.Crime.policeAlertCooldown = 0 end,
        })
        server.setRandom(harness.queueRandom({ 100, 100, 100, 100, 100, 15, 100, 100, 15 }))

        assert.is_false(crimeCheck(server, 'drop'))
        assert.is_true(crimeCheck(server, 'drop'))
        -- risk is back to 0, so the same roll no longer trips the 5% chance
        assert.is_false(crimeCheck(server, 'drop'))
    end)

    it('raises the chance for witnesses and CCTV', function()
        local server = harness.newServer()
        -- inspect base 10 + 2 witnesses * 5 + cctv 20 = 40
        server.setRandom(noEvidence(40))

        assert.is_true(crimeCheck(server, 'inspect', { witnesses = 2, cctv = true }))
    end)

    it('caps the chance at 100', function()
        local server = harness.newServer()
        server.setRandom(noEvidence(100))

        assert.is_true(crimeCheck(server, 'extract', { witnesses = 50, cctv = true }))
    end)

    it('treats an unknown action as a 0% base chance', function()
        local server = harness.newServer()
        server.setRandom(noEvidence(1))

        assert.is_false(crimeCheck(server, 'unknown_action'))
        assert.equals(0, #server.clientEvents)
    end)

    it('is silenced by the police alert cooldown', function()
        local server = harness.newServer()
        server.setRandom(noEvidence(1))
        assert.is_true(crimeCheck(server, 'extract'))

        server.setRandom(noEvidence(1))
        assert.is_false(crimeCheck(server, 'extract'))
        assert.equals(1, #server.clientEvents)

        server.advance(server.config.Crime.policeAlertCooldown + 1)
        server.setRandom(noEvidence(1))
        assert.is_true(crimeCheck(server, 'extract'))
    end)

    it('requires an action and coords', function()
        local server = harness.newServer()

        assert.is_false(server.call('custom_organ_harvest:crimeCheck', 1, nil, COORDS))
        assert.is_false(server.call('custom_organ_harvest:crimeCheck', 1, 'extract', nil))
    end)

    it('is disabled when crime is turned off', function()
        local server = harness.newServer({
            configure = function(config) config.Crime.enabled = false end,
        })
        server.setRandom(noEvidence(1))

        assert.is_false(crimeCheck(server, 'extract'))
        assert.equals(0, #server.clientEvents)
    end)

    it('spawns blood evidence on the client', function()
        local server = harness.newServer()
        -- blood roll succeeds, fingerprints and alert rolls fail
        server.setRandom(harness.queueRandom({ 1, 100, 100 }))

        crimeCheck(server, 'extract')

        local event = server.clientEvents[1]
        assert.equals('custom_organ_harvest:client:spawnEvidence', event.name)
        assert.equals('blood', event.args[2])
        assert.equals(COORDS, event.args[1])
    end)

    it('leaves no blood when the system is disabled', function()
        local server = harness.newServer({
            configure = function(config) config.Crime.blood.enabled = false end,
        })
        -- with blood disabled the roll is skipped: fingerprints then the alert
        server.setRandom(harness.queueRandom({ 100, 100 }))

        crimeCheck(server, 'extract')

        assert.equals(0, #server.clientEvents)
    end)

    it('records fingerprints without notifying the client', function()
        local server = harness.newServer({
            configure = function(config) config.Crime.blood.enabled = false end,
        })
        server.setRandom(harness.queueRandom({ 1, 100 }))

        assert.is_false(crimeCheck(server, 'extract'))
        assert.equals(0, #server.clientEvents)
    end)

    describe('dispatch modes', function()
        it('calls qbx_police when configured', function()
            local server = harness.newServer({
                configure = function(config) config.Crime.dispatch = 'qbx_police' end,
            })
            server.setRandom(noEvidence(1))

            assert.is_true(crimeCheck(server, 'extract'))
            assert.equals(1, #server.dispatches)
            assert.equals('Organ harvesting extract reported', server.dispatches[1].message)
            assert.equals(0, #server.clientEvents)
        end)

        it('stays silent when dispatch is disabled', function()
            local server = harness.newServer({
                configure = function(config) config.Crime.dispatch = 'none' end,
            })
            server.setRandom(noEvidence(1))

            assert.is_true(crimeCheck(server, 'extract'))
            assert.equals(0, #server.dispatches)
            assert.equals(0, #server.clientEvents)
        end)
    end)

    describe('body discovery', function()
        it('schedules a delayed alert when a ped is sedated', function()
            local server = harness.newServer()
            -- no blood, no fingerprints, no immediate alert, discovery roll succeeds
            server.setRandom(harness.queueRandom({ 100, 100, 100, 1 }))

            assert.is_false(crimeCheck(server, 'sedate'))
            assert.equals(server.config.Crime.bodyDiscovery.delay * 1000, server.timers[1].delay)

            assert.equals(1, server.runTimers())
            assert.equals('Organ harvesting body discovered reported', server.clientEvents[1].args[3])
        end)

        it('does not alert when the discovery roll fails', function()
            local server = harness.newServer()
            server.setRandom(harness.queueRandom({ 100, 100, 100, 100 }))

            crimeCheck(server, 'sedate')
            server.runTimers()

            assert.equals(0, #server.clientEvents)
        end)

        it('is not scheduled for other actions', function()
            local server = harness.newServer()
            server.setRandom(noEvidence(100))

            crimeCheck(server, 'extract')

            assert.equals(0, #server.timers)
        end)

        it('is not scheduled when disabled', function()
            local server = harness.newServer({
                configure = function(config) config.Crime.bodyDiscovery.enabled = false end,
            })
            server.setRandom(noEvidence(100))

            crimeCheck(server, 'sedate')

            assert.equals(0, #server.timers)
        end)
    end)
end)
