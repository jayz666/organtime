ServerUtils = {}

function ServerUtils.hasItem(source, item, count)
    return exports.ox_inventory:Search(source, 'count', item) >= (count or 1)
end

function ServerUtils.removeItem(source, item, count)
    return exports.ox_inventory:RemoveItem(source, item, count or 1)
end

function ServerUtils.getCoolerSlots(source)
    local slots = exports.ox_inventory:Search(source, 'slots', Config.Items.cooler)
    if not slots or #slots == 0 then return nil end
    return slots
end

function ServerUtils.getFirstCoolerSlot(source)
    local slots = ServerUtils.getCoolerSlots(source)
    return slots and slots[1] or nil
end

---Persist cooler metadata, keeping the bookkeeping fields consistent.
function ServerUtils.saveCoolerMetadata(source, slot, metadata)
    metadata.lastUpdate = os.time()
    metadata.coolantUntil = metadata.coolantUntil or 0
    exports.ox_inventory:SetMetadata(source, slot.slot, metadata)
    return metadata
end
