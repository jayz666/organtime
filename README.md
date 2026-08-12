# custom_organ_harvest

A complete organ harvesting system for Qbox / FiveM with medical gameplay, preservation, dynamic market, crime risk and contracts.

## Features

- **Sedate, inspect and extract NPCs** with proper medical tools.
- **Carry and transport bodies** in vehicle trunks.
- **Organ quality and donor information** stored in the transplant cooler.
- **Preservation system** with spoil timers, refrigeration and dry-ice refills.
- **Full body harvesting** with 8 organs, each with rarity, value and extraction time.
- **Dynamic economy** with multiple buyers, supply/demand, rare requests and blood-type bonuses.
- **Crime & risk** with witnesses, CCTV, fingerprints, blood evidence, noise and police alerts.
- **Contract system** with timed requests, difficulty, reputation rewards and large payouts.

## Dependencies

- `ox_lib`
- `ox_target`
- `ox_inventory`
- `qbx_core`

## Installation

1. Copy the `custom_organ_harvest` folder into your `resources` directory.
2. Add the items from `install/items.lua` into `ox_inventory/data/items.lua` (or use the `qbx_core` item conversion after adding them to `qbx_core/shared/items.lua`).
3. Copy the PNG images from `install/images/` into `ox_inventory/web/images/` if you have them. If not, the default missing-image icon will show.
4. Add the following to your `server.cfg`:

```
ensure custom_organ_harvest
```

## Items added

- `magic_dust` - Sedation powder.
- `scalpel` - Inspection tool.
- `bonesaw` - Extraction tool.
- `surgical_kit` - Required for extraction.
- `preservation_solution` - Optional quality boost.
- `portable_scanner` - Required to inspect organs.
- `transplant_cooler` - Stores harvested organs (use the item to inspect contents).
- `dry_ice` - Refrigerates a cooler (use the item).
- `hack_zero` - One-off cash item.

## Configuration

All gameplay values are in `config.lua`.

| Section | Purpose |
|---|---|
| `Config.Organs` | Organ list with price, extraction time and rarity. |
| `Config.Buyers` | Multiple buyer NPC locations, models and blips. |
| `Config.Market` | Dynamic market multipliers, demand and bonuses. |
| `Config.Crime` | Witness/CCTV chances, police dispatch, evidence. |
| `Config.OrganQuality` | Base quality ranges, weapon damage, extraction mistakes. |
| `Config.MedicalEquipment` | Required/optional medical tools. |
| `Config.Preservation` | Spoil time, quality loss, dry-ice duration. |
| `Config.DonorInfo` | Blood types, sexes, age range, causes of death. |
| `Config.Contracts` | Payouts, reputation, max active contracts. |

## Usage

1. Sedate an NPC with `magic_dust`.
2. Inspect the body (requires `scalpel` and `portable_scanner`).
3. Extract organs with `bonesaw` and `surgical_kit` (optional `preservation_solution`).
4. Carry the body with `G` (drop) or store it in a vehicle trunk.
5. Place organs in a `transplant_cooler`.
6. Use `dry_ice` to refrigerate the cooler and slow spoilage.
7. Sell organs to a buyer or complete contracts from the same NPC.
8. Avoid witnesses, CCTV and blood evidence to stay off the police radar.

## Client exports

- `exports.custom_organ_harvest.useCooler()` - Show cooler contents.
- `exports.custom_organ_harvest.useHackZero()` - Use the hack item.
- `exports.custom_organ_harvest.refillCoolant()` - Use dry ice.
- `exports.custom_organ_harvest.openContracts()` - View active contracts.

## Server-side dispatch

Police alerts are sent through the event configured in `Config.Crime.dispatch`:

- `custom` - fires `Config.Crime.dispatchEvent` (`custom_organ_harvest:client:policeAlert` by default).
- `qbx_police` - pcalls `exports.qbx_police:SendDispatch`.
- `none` - only prints to console.

## Error handling

Every server callback that can fail answers with a table: `{ success = true, ... }` on success or
`{ success = false, error = '<code>' }` on failure. The client maps each code to a
notification, so players are told what actually went wrong (missing tool, full cooler,
inventory failure, payment failure, ...) instead of a generic message.

Failures coming from `ox_inventory`, `qbx_core`, `qbx_police` and native calls are
pcall-wrapped and printed to the server console with an `[ERROR]`/`[WARN]` prefix
instead of being discarded. Items and organs are only consumed once the operation is
known to be possible, and payouts are made before the cooler is emptied.

## Notes

- The supplied PNG images in `install/images/` are named for the items, but you may need to add real images.
- Update `Config.Crime.cctv.cameras` with actual camera positions on your map.
- Balance prices and chances in `config.lua` before production use.
