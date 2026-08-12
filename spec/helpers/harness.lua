--- Test harness that loads the resource scripts outside of FiveM.
--
-- The client and server scripts are plain Lua chunks that rely on globals
-- injected by the CFX runtime (natives, `Config`, `lib`, `exports`).  The
-- harness builds such an environment, loads the real scripts into it and
-- exposes everything they register so specs can call it directly.

local harness = {}

local ROOT = (function()
    local dir = os.getenv('ORGANTIME_ROOT')
    if dir and #dir > 0 then return dir end
    local source = debug.getinfo(1, 'S').source:sub(2)
    return source:gsub('spec/helpers/harness%.lua$', '')
end)()

harness.root = ROOT

--------------------------------------------------------------------------------
-- vector3
--------------------------------------------------------------------------------

local vec3mt = {}
vec3mt.__index = vec3mt

local function vec3(x, y, z)
    if type(x) == 'table' then return setmetatable({ x = x.x, y = x.y, z = x.z }, vec3mt) end
    return setmetatable({ x = x or 0.0, y = y or 0.0, z = z or 0.0 }, vec3mt)
end

vec3mt.__add = function(a, b) return vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
vec3mt.__sub = function(a, b) return vec3(a.x - b.x, a.y - b.y, a.z - b.z) end
vec3mt.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
vec3mt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
vec3mt.__tostring = function(v) return ('vec3(%s, %s, %s)'):format(v.x, v.y, v.z) end

harness.vec3 = vec3

--- Jenkins one-at-a-time hash, the algorithm behind the CFX `joaat` native.
local function joaat(text)
    local hash = 0
    for i = 1, #text do
        hash = (hash + text:lower():byte(i)) & 0xFFFFFFFF
        hash = (hash + (hash << 10)) & 0xFFFFFFFF
        hash = hash ~ (hash >> 6)
    end
    hash = (hash + (hash << 3)) & 0xFFFFFFFF
    hash = hash ~ (hash >> 11)
    return (hash + (hash << 15)) & 0xFFFFFFFF
end

harness.joaat = joaat

--------------------------------------------------------------------------------
-- deterministic math.random / os.time
--------------------------------------------------------------------------------

--- Random stub that always returns the lowest allowed value.
function harness.minRandom()
    return function(m, n)
        if not m then return 0.0 end
        if not n then return 1 end
        return m
    end
end

--- Random stub that always returns the highest allowed value.
function harness.maxRandom()
    return function(m, n)
        if not m then return 1.0 - 1e-12 end
        if not n then return m end
        return n
    end
end

--- Random stub returning `values` in order; falls back to the lowest allowed
--- value once the queue is drained.
function harness.queueRandom(values)
    local index = 0
    return function(m, n)
        index = index + 1
        local value = values[index]
        if value ~= nil then return value end
        if not m then return 0.0 end
        if not n then return 1 end
        return m
    end
end

--------------------------------------------------------------------------------
-- ox_inventory stub
--------------------------------------------------------------------------------

local inventoryMethods = {}
inventoryMethods.__index = inventoryMethods

--- Set the amount of a stackable item owned by `source`.
function inventoryMethods:setItem(source, name, count)
    self.items[source] = self.items[source] or {}
    self.items[source][name] = count
end

--- Add a cooler slot for `source` and return it.
function inventoryMethods:addSlot(source, name, metadata)
    self.slots[source] = self.slots[source] or {}
    local slot = { slot = #self.slots[source] + 1, name = name, count = 1, metadata = metadata }
    table.insert(self.slots[source], slot)
    return slot
end

function inventoryMethods:Search(source, kind, item)
    self.searches[#self.searches + 1] = { source = source, kind = kind, item = item }
    if kind == 'count' then
        return (self.items[source] or {})[item] or 0
    end
    local found = {}
    for _, slot in ipairs(self.slots[source] or {}) do
        if slot.name == item then table.insert(found, slot) end
    end
    return found
end

function inventoryMethods:RemoveItem(source, item, count)
    count = count or 1
    self.removed[#self.removed + 1] = { source = source, item = item, count = count }
    local owned = (self.items[source] or {})[item] or 0
    if owned < count then return false end
    self.items[source][item] = owned - count
    return true
end

function inventoryMethods:SetMetadata(source, slotId, metadata)
    self.metadataWrites[#self.metadataWrites + 1] = { source = source, slot = slotId, metadata = metadata }
    for _, slot in ipairs(self.slots[source] or {}) do
        if slot.slot == slotId then slot.metadata = metadata end
    end
end

local function newInventory()
    return setmetatable({
        items = {},
        slots = {},
        removed = {},
        searches = {},
        metadataWrites = {},
    }, inventoryMethods)
end

harness.newInventory = newInventory

--------------------------------------------------------------------------------
-- shared environment
--------------------------------------------------------------------------------

local function loadChunk(env, path, transform)
    local file = assert(io.open(ROOT .. path, 'r'))
    local source = file:read('a')
    file:close()
    if transform then source = transform(source) end
    return assert(load(source, '@' .. path, 't', env))
end

--- CFX compile time hashes (`\`GROUP_PISTOL\``) are not valid Lua, rewrite them
--- into `joaat` calls so the config can be loaded by a stock interpreter.
local function rewriteHashLiterals(source)
    return (source:gsub('`([%w_]+)`', "joaat('%1')"))
end

local function newEnv(opts)
    local env = {}
    local clock = { now = opts.time or 1700000000 }

    env.joaat = joaat
    env.vec3 = vec3
    env.vector3 = vec3
    env.math = setmetatable({ random = opts.random or harness.minRandom() }, { __index = math })
    env.os = setmetatable({ time = function() return clock.now end }, { __index = os })

    setmetatable(env, { __index = _G })

    return env, clock
end

local function loadConfig(env)
    loadChunk(env, 'config.lua', rewriteHashLiterals)()
    return env.Config
end

--------------------------------------------------------------------------------
-- server
--------------------------------------------------------------------------------

--- Load `server/main.lua` in a stubbed environment.
-- @param opts table? `random`, `time`, `weaponGroups` (hash -> group), `configure`
-- @return table harness with `callbacks`, `events`, `inventory`, `money`, ...
function harness.newServer(opts)
    opts = opts or {}

    local env, clock = newEnv(opts)
    local config = loadConfig(env)
    if opts.configure then opts.configure(config) end

    local server = {
        config = config,
        env = env,
        callbacks = {},
        events = {},
        inventory = opts.inventory or newInventory(),
        money = {},
        clientEvents = {},
        timers = {},
        dispatches = {},
        peds = {},
    }

    --- Move the stubbed clock forward (seconds).
    function server.advance(seconds)
        clock.now = clock.now + seconds
    end

    function server.setTime(value)
        clock.now = value
    end

    function server.now()
        return clock.now
    end

    --- Replace the random stub after load (market generation happens on load).
    function server.setRandom(fn)
        env.math.random = fn
    end

    --- Invoke a registered `lib.callback`.
    function server.call(name, ...)
        local callback = server.callbacks[name]
        assert(callback, ('callback %s is not registered'):format(name))
        return callback(...)
    end

    --- Fire a registered event handler with `source` set like the CFX runtime.
    function server.trigger(name, source, ...)
        local handlers = server.events[name]
        assert(handlers, ('event %s has no handler'):format(name))
        env.source = source
        for _, handler in ipairs(handlers) do handler(...) end
        env.source = nil
    end

    --- Run every timer scheduled through `SetTimeout`.
    function server.runTimers()
        local pending = server.timers
        server.timers = {}
        for _, timer in ipairs(pending) do timer.callback() end
        return #pending
    end

    env.lib = {
        callback = {
            register = function(name, fn) server.callbacks[name] = fn end,
        },
    }

    env.exports = {
        ox_inventory = server.inventory,
        qbx_core = {
            AddMoney = function(_, source, account, amount, reason)
                table.insert(server.money, { source = source, account = account, amount = amount, reason = reason })
                return true
            end,
        },
        qbx_police = {
            SendDispatch = function(_, coords, message)
                table.insert(server.dispatches, { coords = coords, message = message })
            end,
        },
    }

    env.TriggerClientEvent = function(name, target, ...)
        table.insert(server.clientEvents, { name = name, target = target, args = { ... } })
    end

    env.SetTimeout = function(delay, callback)
        table.insert(server.timers, { delay = delay, callback = callback })
    end

    env.AddEventHandler = function(name, handler)
        server.events[name] = server.events[name] or {}
        table.insert(server.events[name], handler)
    end

    env.GetWeapontypeGroup = function(hash)
        local groups = opts.weaponGroups or {}
        return groups[hash] or 0
    end

    --- Place a player at `coords` so proximity checks succeed.
    function server.setPlayerCoords(source, coords)
        server.peds[source] = coords
    end

    env.GetPlayerPed = function(source)
        return source
    end

    env.GetEntityCoords = function(ped)
        return server.peds[ped] or vec3(0.0, 0.0, 0.0)
    end

    loadChunk(env, 'server/main.lua')()

    return server
end

--------------------------------------------------------------------------------
-- client
--------------------------------------------------------------------------------

--- Load `client/main.lua` in a stubbed environment.
-- @param opts table? `random`, `time`, `callbacks` (name -> fn or value), `pool`
-- @return table harness with `exports`, `targets`, `notifications`, ...
function harness.newClient(opts)
    opts = opts or {}

    local env, clock = newEnv(opts)
    local config = loadConfig(env)
    if opts.configure then opts.configure(config) end

    local client = {
        config = config,
        env = env,
        exports = {},
        notifications = {},
        contexts = {},
        shownContexts = {},
        keybinds = {},
        netEvents = {},
        threads = {},
        calls = {},
        progressResults = {},
        alertResults = {},
        entities = {},
        targets = { globalPed = {}, globalVehicle = {}, localEntity = {} },
    }

    local callbackResults = opts.callbacks or {}

    --- Set (or replace) the value returned by a server callback.
    function client.setCallback(name, value)
        callbackResults[name] = value
    end

    function client.advance(seconds)
        clock.now = clock.now + seconds
    end

    function client.now()
        return clock.now
    end

    --- Find a registered ox_target option by name.
    function client.target(list, name)
        for _, option in ipairs(client.targets[list]) do
            if option.name == name then return option end
        end
        return nil
    end

    --- Run the buyer-NPC `CreateThread` bodies.
    function client.runThreads()
        local pending = client.threads
        client.threads = {}
        for _, thread in ipairs(pending) do thread() end
        return #pending
    end

    local function resolveCallback(name, ...)
        table.insert(client.calls, { name = name, args = { ... } })
        local value = callbackResults[name]
        if type(value) == 'function' then return value(...) end
        return value
    end

    env.lib = {
        callback = { await = function(name, _, ...) return resolveCallback(name, ...) end },
        notify = function(data) table.insert(client.notifications, data) end,
        registerContext = function(data) client.contexts[data.id] = data end,
        showContext = function(id) table.insert(client.shownContexts, id) end,
        addKeybind = function(data) client.keybinds[data.name] = data end,
        requestAnimDict = function() end,
        progressBar = function(data)
            table.insert(client.progressResults, data)
            if opts.progressBar == nil then return true end
            if type(opts.progressBar) == 'function' then return opts.progressBar(data) end
            return opts.progressBar
        end,
        alertDialog = function(data)
            table.insert(client.alertResults, data)
            if opts.alertDialog == nil then return 'confirm' end
            if type(opts.alertDialog) == 'function' then return opts.alertDialog(data) end
            return opts.alertDialog
        end,
    }

    local resourceExports = {
        ox_target = {
            addGlobalPed = function(_, options)
                for _, option in ipairs(options) do table.insert(client.targets.globalPed, option) end
            end,
            addGlobalVehicle = function(_, options)
                for _, option in ipairs(options) do table.insert(client.targets.globalVehicle, option) end
            end,
            addLocalEntity = function(_, entity, options)
                for _, option in ipairs(options) do
                    table.insert(client.targets.localEntity, { entity = entity, option = option })
                end
            end,
        },
        custom_organ_harvest = setmetatable({}, {
            __index = function(_, name)
                return function(...) return client.exports[name](...) end
            end,
        }),
    }

    env.exports = setmetatable(resourceExports, {
        __call = function(_, name, fn) client.exports[name] = fn end,
    })

    env.cache = { ped = 'player_ped' }

    env.CreateThread = function(fn) table.insert(client.threads, fn) end
    env.Wait = function() end

    env.RegisterNetEvent = function(name, handler)
        client.netEvents[name] = handler
    end

    --- Register a stub entity so natives report sane values for it.
    function client.addEntity(entity, data)
        client.entities[entity] = data or {}
        return entity
    end

    local function entityData(entity)
        client.entities[entity] = client.entities[entity] or {}
        return client.entities[entity]
    end

    client.natives = {}

    -- Natives whose return value the scripts branch on.
    env.GetGamePool = function() return opts.pool or {} end
    env.IsPedAPlayer = function(entity) return entityData(entity).player == true end
    env.IsEntityDead = function(entity) return entityData(entity).dead == true end
    env.DoesEntityExist = function(entity) return entityData(entity).exists ~= false end
    env.GetEntityCoords = function(entity) return entityData(entity).coords or vec3(0.0, 0.0, 0.0) end
    env.GetOffsetFromEntityInWorldCoords = function(entity) return entityData(entity).coords or vec3(0.0, 0.0, 0.0) end
    env.GetGroundZFor_3dCoord = function(_, _, z) return true, z end
    env.NetworkGetNetworkIdFromEntity = function(entity) return entityData(entity).netId or entity end
    env.GetPedCauseOfDeath = function(entity) return entityData(entity).causeOfDeath end
    env.HasModelLoaded = function() return true end
    env.GetPedBoneIndex = function() return 1 end
    env.CreatePed = function() return 'buyer_ped' end
    env.CreateObject = function() return 'prop' end
    env.AddBlipForCoord = function() return 'blip' end

    -- Natives called only for their side effect: record the calls so specs can
    -- assert that (for example) a body was frozen or made invisible.
    local recorded = {
        'SetEntityHealth', 'SetPedToRagdoll', 'SetEntityCoords', 'SetEntityVisible',
        'SetEntityCollision', 'FreezeEntityPosition', 'AttachEntityToEntity', 'DetachEntity',
        'TaskPlayAnim', 'ClearPedTasks', 'RequestModel', 'SetModelAsNoLongerNeeded',
        'SetEntityAsNoLongerNeeded', 'PlaceObjectOnGroundProperly', 'SetEntityInvincible',
        'SetBlockingOfNonTemporaryEvents', 'SetBlipSprite', 'SetBlipColour', 'SetBlipScale',
        'SetBlipAsShortRange', 'BeginTextCommandSetBlipName', 'AddTextComponentSubstringPlayerName',
        'EndTextCommandSetBlipName',
    }

    for _, name in ipairs(recorded) do
        client.natives[name] = {}
        env[name] = function(...)
            table.insert(client.natives[name], { ... })
        end
    end

    loadChunk(env, 'client/main.lua')()

    return client
end

return harness
