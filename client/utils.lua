ClientUtils = {}

function ClientUtils.notify(title, description, notifyType)
    lib.notify({ title = title, description = description, type = notifyType or 'inform' })
end

---Request a model and wait for it to load, returning its hash.
function ClientUtils.loadModel(name)
    local model = type(name) == 'number' and name or joaat(name)
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    return model
end

function ClientUtils.playAnim(dict, clip)
    lib.requestAnimDict(dict)
    TaskPlayAnim(cache.ped, dict, clip, 8.0, -8.0, -1, 1, 0, false, false, false)
end

function ClientUtils.stopAnim()
    ClearPedTasks(cache.ped)
end

---Progress bar shared by every medical action (sedate/inspect/extract).
function ClientUtils.medicalProgress(duration, label)
    return lib.progressBar({
        duration = duration,
        label = label,
        useWhileDead = false,
        canCancel = true,
        disable = { move = true, car = true, combat = true },
        anim = { dict = 'mini@repair', clip = 'fixing_a_ped' }
    })
end

---Drop a ped on the ground at `coords` and ragdoll it.
function ClientUtils.placePedOnGround(ped, coords)
    local _, groundZ = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z, false)
    SetEntityCoords(ped, coords.x, coords.y, groundZ, false, false, false, false)
    SetPedToRagdoll(ped, 1000, 1000, 0, false, false, false)
end

function ClientUtils.setPedStored(ped, stored)
    SetEntityVisible(ped, not stored)
    SetEntityCollision(ped, not stored, not stored)
    FreezeEntityPosition(ped, stored)
end

function ClientUtils.showMenu(id, title, options)
    lib.registerContext({ id = id, title = title, options = options })
    lib.showContext(id)
end
