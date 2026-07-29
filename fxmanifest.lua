fx_version 'cerulean'
game 'gta5'

name 'cobra-robbery'
author 'Cobra Development'
description 'Unified player + NPC robbery and hostage system'
version '2.0.0'
lua54 'yes'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/app.js',
    'html/style.css'
}

shared_scripts {
    '@qb-core/shared/locale.lua',
    'config.lua',
    'shared.lua',
}

client_scripts {
    'client/main.lua',     -- shared bootstrap (QBCore, Notify, HasAllowedWeapon) + player robbery
    'client/dispatch.lua',
    'client/npc.lua',
}

server_scripts {
    'server/main.lua',     -- shared bootstrap (QBCore, Notify) + player robbery
    'server/npc.lua',
    'server/webhook.lua',
}

-- NOTE: a strict fxmanifest `dependencies` block was here briefly. Removed —
-- on some FXServer builds, an unmet or misnamed dependency causes the
-- ENTIRE resource to silently fail to start (not just wait), often with
-- only an easy-to-miss console line. The retry-loop guards already in
-- client/main.lua and client/npc.lua (Wait-until-started loops around
-- every qb-core/qb-target export call) do the same readiness job without
-- that failure mode — they wait, they don't hard-fail the resource.
--
-- Just make sure qb-core, qb-target, and qs-inventory are `ensure`d
-- ABOVE cobra-robbery in server.cfg for clean, fast startup; the retry
-- loops are the safety net if that order is ever violated.
