# cobra-robbery

### Unified player + NPC robbery and hostage system (v2.0.0)

Merged resource for QBCore: robbing restrained/incapacitated players (cuffed, ziptied, hands-up, unconscious, dead) and threatening/robbing/taking-hostage ambient NPCs. Replaces the standalone `cobra-hostage` resource — one set of dependencies, one shared weapon list, one Discord webhook.

---

## Dependencies

| Resource | Required |
|---|---|
| `qb-core` | ✅ |
| `qb-target` | ✅ (both player-robbery and NPC-robbery targeting) |
| `qs-inventory` | ✅ (see note below — **not** inventory-agnostic) |
| `ox_lib` | Optional (used for notifications/callbacks if present, falls back to QBCore otherwise) |
| `ps-dispatch` | Optional (NPC robbery/hostage/execution alerts — silently skipped if not running) |
| `rpemotes-reborn` | Optional (adds its hands-up state as a robbable condition) |
| `qb-policejob` | Optional (cuffed-state fallback check) |
| `osp-ambulance` | Optional (unconscious/dead robbable states) |

**No `dependencies` block is declared in `fxmanifest.lua` on purpose** — on some FXServer builds an unmet/misnamed dependency entry silently fails the *entire* resource to start rather than just waiting. The retry loops already in `client/main.lua` and `client/npc.lua` (wait-until-started around every `qb-core`/`qb-target` export call) do the same readiness job without that failure mode. Just make sure `qb-core`, `qb-target`, and `qs-inventory` are `ensure`d **above** `cobra-robbery` in `server.cfg`.

### ⚠️ qs-inventory is a hard dependency, not a bridge

This resource calls `qs-inventory`'s exports **directly** — it is not written against an inventory-agnostic bridge layer:

- `exports['qs-inventory']:SearchPlayer(robberSrc, targetSrc)` — opens the target's inventory when a restrained/cuffed player is robbed (`server/main.lua`), with a `qs-inventory:client:openInventory` client-event fallback if the export call fails.
- `exports['qs-inventory']:AddItem(src, item, amount, nil, metadata)` — pays out NPC robbery/hostage loot (`server/npc.lua`).
- `Config.NPCRobbery.BlackMoneyItem` (default `'black_money'`) is a plain **qs-inventory item name** with no metadata — quantity *is* the dollar amount.

If your server runs `ox_inventory`, `qb-inventory`, or anything else, these calls in `server/main.lua` and `server/npc.lua` will need to be rewritten against that inventory's own API before this resource will work — there is no swap-in compatibility layer for other inventories.

---

## Player Commands / Debug

| Command | Description |
|---|---|
| `/rob_debugstate` | Prints every known restraint statebag found on the nearest player (unrestricted, works from F8) |
| `/rob_debugtarget` | Prints qb-target/qb-core resource state + weapon check for the local player |
| `/rob_debugnpc` | Full eligibility dump for the nearest NPC ped |
| `/cobratesthostage` | Fires a test `Robbery` dispatch alert at your current position |

---

## Configuration (`config.lua`)

- `Config.AllowedWeapons` — single source of truth for "valid weapon to threaten/rob with", shared by both the player-robbery and NPC-robbery systems. Empty table `{}` permits any non-unarmed weapon.
- `Config.PlayerRobbery` — restraint statebag keys, rob animation, cooldown, target distance. `Enabled = false` fully disables this half (target option never registers, server event rejected).
- `Config.NPCRobbery` — per-action toggles (`kneel`/`money`/`follow`/`hostage`), resist chance, follow/hostage tuning, blacklists, loot table, police-count gating, money payout type.
- `Config.Dispatch` — `ps-dispatch` alert codes for robbery/hostage/execution.
- `Config.Webhook` — shared Discord logging for both subsystems.

### Server-side loot validation

`server/npc.lua`'s `giveLoot` handler independently re-validates every payout — it never trusts the client's reported loot as-is:

- **Money** is clamped to `Config.NPCRobbery.Loot.money.max`.
- **Items** must match an entry in `Config.NPCRobbery.Loot.items` by name — anything not on that list is rejected outright — and the amount is clamped to that item's own configured `min`/`max`. Item `metadata` from the client is never trusted and is always dropped.
- The whole event is rate-limited per player to once per `Config.NPCRobbery.GlobalCooldownMs`.

This exists because the NPC ped itself is an ambient, client-only entity with no server-side handle — the server can't independently verify a specific interaction happened, so instead it caps every payout to exactly what `Config.NPCRobbery.Loot` allows, at the pace the config already implies.

---

## How It Works

**Player robbery:** qb-target option appears on any player ped whose restraint statebags say they're cuffed/ziptied/hands-up/unconscious/dead → robber plays a hold-up animation → server re-validates proximity, restraint state, and rate limit independently → target's inventory opens via `qs-inventory:SearchPlayer`.

**NPC robbery/hostage:** qb-target option appears on eligible ambient peds (not blacklisted by model/rel-group, not already hostage-controlled) → threaten menu (kneel / demand money / force to follow / take hostage / leave) → NPC may resist (spawns armed and attacks) → money/item loot drops as a pickup-able prop, server validates and pays out on collection → hostage taking attaches the ped and exposes release/execute hotkeys.
