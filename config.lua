Config = {}

Config.Items = {
    magicDust = 'magic_dust',
    scalpel = 'scalpel',
    bonesaw = 'bonesaw',
    cooler = 'transplant_cooler',
    hackZero = 'hack_zero',
}

Config.Security = {
    -- Maximum distance (in game units) between a player and the entity/buyer they interact with.
    maxInteractDistance = 5.0,
    -- Highest witness count accepted from a client before it is clamped.
    maxWitnesses = 50,
    -- Minimum delay (ms) between two calls of the same server callback for one player.
    callbackCooldown = {
        crimeCheck = 500,
        sedate = 750,
        inspect = 750,
        extract = 750,
        sell = 1000,
        cooler = 500,
        coolant = 1000,
        contract = 1000,
        contractComplete = 1000,
        hackZero = 1000,
    },
    -- Jobs that receive organ harvesting dispatch alerts.
    policeJobs = { 'police', 'sheriff', 'bcso', 'sasp' },
}

Config.Organs = {
    { name = 'heart',         label = 'Heart',           price = 15000, time = 12000, rarity = 1.0 },
    { name = 'liver',         label = 'Liver',           price = 12000, time = 10000, rarity = 1.0 },
    { name = 'left_kidney',   label = 'Left Kidney',     price = 8000,  time = 7000,  rarity = 1.0 },
    { name = 'right_kidney',  label = 'Right Kidney',    price = 8000,  time = 7000,  rarity = 1.0 },
    { name = 'left_lung',     label = 'Left Lung',       price = 9000,  time = 9000,  rarity = 1.0 },
    { name = 'right_lung',    label = 'Right Lung',      price = 9000,  time = 9000,  rarity = 1.0 },
    { name = 'pancreas',      label = 'Pancreas',        price = 7000,  time = 6000,  rarity = 0.6 },
    { name = 'corneas',       label = 'Corneas',         price = 5000,  time = 4000,  rarity = 0.8 },
}

Config.MaxCoolerStorage = 8

Config.SedateDuration = 3000
Config.InspectDuration = 5000
Config.ExtractDuration = 7000 -- fallback if an organ does not define a time

Config.SkillDifficulty = { 'easy' }

Config.Buyers = {
    {
        id = 'hospital_buyer',
        label = 'Hospital Buyer',
        model = 's_m_m_scientist_01',
        coords = vec3(3471.00, 3715.42, 35.64),
        heading = 90.73,
        blip = { enabled = true, sprite = 310, colour = 1, scale = 0.8, label = 'Hospital Buyer' },
    },
    {
        id = 'black_market_buyer',
        label = 'Black Market Buyer',
        model = 's_m_y_dealer_01',
        coords = vec3(3461.00, 3705.42, 35.64),
        heading = 90.73,
        blip = { enabled = true, sprite = 310, colour = 2, scale = 0.8, label = 'Black Market Buyer' },
    },
}

Config.Market = {
    demandMin = 3,
    demandMax = 8,
    priceMultiplierMin = 0.8,
    priceMultiplierMax = 1.4,
    rareRequestChance = 50,
    rareRequestBonus = 1.5,
    bloodTypeChance = 60,
    bloodTypeBonus = 1.25,
    qualityBonus = true,
    noDemandPrice = 0,
}

Config.Crime = {
    enabled = true,
    dispatch = 'custom', -- 'custom', 'qbx_police', 'none'
    dispatchEvent = 'custom_organ_harvest:client:policeAlert',
    actionChance = {
        sedate = 25,
        inspect = 10,
        extract = 35,
        carry = 15,
        drop = 5,
    },
    witnessMultiplier = 5, -- +% per nearby non-dead ped
    cctvMultiplier = 20,
    riskIncrease = 10,
    maxRisk = 100,
    policeAlertCooldown = 60,
    blood = {
        enabled = true,
        chance = 30,
        prop = 'p_bloodsplat_s',
    },
    fingerprints = {
        enabled = true,
        chance = 20,
    },
    cctv = {
        enabled = true,
        range = 15.0,
        cameras = {
            vec3(0.0, 0.0, 0.0), -- add real CCTV positions here
        },
    },
    bodyDiscovery = {
        enabled = true,
        delay = 300,
        chance = 40,
    },
}

Config.OrganQuality = {
    enabled = true,
    baseMin = 50,
    baseMax = 100,
    degradation = { min = 0, max = 10 },
    gunshot = { min = 5, max = 25 },
    explosion = { min = 15, max = 40 },
    extractionMistake = {
        chance = 20,
        min = 5,
        max = 15,
    },
    weaponGroups = {
        guns = { `GROUP_PISTOL`, `GROUP_SMG`, `GROUP_RIFLE`, `GROUP_MG`, `GROUP_SHOTGUN`, `GROUP_SNIPER` },
        explosions = { `GROUP_THROWN`, `GROUP_HEAVY` },
    }
}

Config.MedicalEquipment = {
    surgicalKit = 'surgical_kit',
    preservationSolution = 'preservation_solution',
    portableScanner = 'portable_scanner',

    inspect = {
        requireScanner = true,
    },

    extract = {
        requireSurgicalKit = true,
        consumeSurgicalKit = true,
        consumePreservation = true,
        qualityBonus = {
            surgicalKit = 10,
            preservationSolution = 15,
        },
        failChance = 15,
        failDamage = { min = 20, max = 50 },
    },
}

Config.Preservation = {
    spoilMinutes = 30,
    qualityLossPerMinute = 1.0,
    refrigeratedLossFactor = 0.2,
    spoilQuality = 0,
    coolantItem = 'dry_ice',
    coolantMinutes = 10,
    coolantMaxStack = 60,
}

Config.Contracts = {
    enabled = true,
    maxActive = 3,
    timeLimit = 2700, -- 45 minutes in seconds
    payoutMultiplier = 2.0,
    baseReputation = 10,
    requestCooldown = 60,
    bloodTypeMultiplier = 1.25,
    negativeRhMultiplier = 1.4,
}

Config.DonorInfo = {
    bloodTypes = { 'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-' },
    sexes = { 'Male', 'Female' },
    ageMin = 18,
    ageMax = 70,
    idPrefix = 'DONOR-',
    causes = {
        unknown = 'Unknown',
        sedation = 'Chemical sedation',
        gunshot = 'Gunshot wound',
        explosion = 'Explosive trauma',
        melee = 'Blunt/sharp trauma',
        accident = 'Accident',
    }
}

Config.Carry = {
    animDict = 'anim@heists@box_carry@',
    animClip = 'idle',
    boneIndex = 24818,
    offset = { x = 0.0, y = -0.55, z = 0.0 },
    rotation = { x = 0.0, y = 0.0, z = 0.0 },
    dropKey = 'G'
}

Config.VehicleStorage = {
    putInLabel = 'Put body in trunk',
    takeOutLabel = 'Take body from trunk'
}
