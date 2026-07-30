    -- Organ harvesting tools - add these to ox_inventory/data/items.lua
    ['transplant_cooler'] = {
        label = 'Transplant Cooler',
        weight = 10000,
        stack = false,
        close = true,
        description = '(Used To Transport Organs)',
        client = {
            image = 'transplant_cooler.png',
            export = 'custom_organ_harvest.useCooler'
        }
    },

    ['hack_zero'] = {
        label = 'H4ck z3r0',
        weight = 1000,
        stack = false,
        close = true,
        description = 'Used To Hack Databases',
        client = {
            image = 'hack_zero.png',
            export = 'custom_organ_harvest.useHackZero'
        }
    },

    ['magic_dust'] = {
        label = 'Magic Powder',
        weight = 1000,
        stack = true,
        close = true,
        description = 'Used To Make People Sleep For A Long Time',
        client = {
            image = 'magic_dust.png'
        }
    },

    ['scalpel'] = {
        label = 'Surgery Scalpel',
        weight = 1000,
        stack = false,
        close = true,
        description = 'Used To Cut Into People',
        client = {
            image = 'scalpel.png'
        }
    },

    ['bonesaw'] = {
        label = 'Surgery Saw',
        weight = 2000,
        stack = false,
        close = true,
        description = 'Used To Cut Deeper Into People',
        client = {
            image = 'bonesaw.png'
        }
    },

    ['surgical_kit'] = {
        label = 'Surgical Kit',
        weight = 3000,
        stack = false,
        close = true,
        description = 'Required for organ extraction',
        client = {
            image = 'surgical_kit.png'
        }
    },

    ['preservation_solution'] = {
        label = 'Preservation Solution',
        weight = 500,
        stack = true,
        close = true,
        description = 'Keeps harvested organs in better condition',
        client = {
            image = 'preservation_solution.png'
        }
    },

    ['portable_scanner'] = {
        label = 'Portable Scanner',
        weight = 2500,
        stack = false,
        close = true,
        description = 'Identifies viable organs before extraction',
        client = {
            image = 'portable_scanner.png'
        }
    },

    ['dry_ice'] = {
        label = 'Dry Ice',
        weight = 300,
        stack = true,
        close = true,
        description = 'Keeps a transplant cooler refrigerated',
        client = {
            image = 'dry_ice.png',
            export = 'custom_organ_harvest.refillCoolant'
        }
    },
