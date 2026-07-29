--[[---------------------------------------------------------------------------
    cobra-robbery | config.lua  v2.0.0
    Cobra Development

    Merged resource: player robbery (restrained/cuffed/handsup/unconscious/
    dead players) + NPC robbery & hostage system. One resource, one weapon
    list, one set of dependencies — replaces the standalone cobra-hostage.
---------------------------------------------------------------------------]]

Config = {}

Config.Debug = false

-- 'auto' tries ox_lib notify first, falls back to QBCore.Functions.Notify.
-- 'qb' / 'ox' force one or the other.
Config.Notifications = 'auto'

--------------------------------------------------------------------
-- SHARED WEAPON LIST
--
-- This is the single source of truth for "is this a valid weapon to
-- threaten/rob someone with" — used by BOTH the player-robbery system
-- and the NPC-robbery system. This is the same curated list that used
-- to live only in the NPC config; player robbery now uses it too
-- instead of its own separate (much larger) weapon table.
--
-- Set to {} to permit ANY non-unarmed weapon (not recommended).
--------------------------------------------------------------------
Config.AllowedWeapons = {
    -- Pistols
    [`WEAPON_PISTOL`]          = true,
    [`WEAPON_COMBATPISTOL`]    = true,
    [`WEAPON_PISTOL_MK2`]      = true,
    [`WEAPON_PISTOL50`]        = true,
    [`WEAPON_REVOLVER`]        = true,
    [`WEAPON_REVOLVER_MK2`]    = true,
    [`WEAPON_DOUBLEACTION`]    = true,
    [`WEAPON_NAVYREVOLVER`]    = true,
    [`WEAPON_CERAMICPISTOL`]   = true,
    [`WEAPON_APPISTOL`]        = true,
    [`WEAPON_SNSPISTOL`]       = true,
    [`WEAPON_SNSPISTOL_MK2`]   = true,
    [`WEAPON_HEAVYPISTOL`]     = true,
    [`WEAPON_VINTAGEPISTOL`]   = true,
    [`WEAPON_MARKSMANPISTOL`]  = true,

    -- Compact SMGs / shotguns (concealable enough to threaten with)
    [`WEAPON_MICROSMG`]        = true,
    [`WEAPON_MINISMG`]         = true,
    [`WEAPON_MACHINEPISTOL`]   = true,
    [`WEAPON_SAWNOFFSHOTGUN`]  = true,
    [`WEAPON_DBSHOTGUN`]       = true,

    -- Melee
    [`WEAPON_KNIFE`]           = true,
    [`WEAPON_SWITCHBLADE`]     = true,
    [`WEAPON_DAGGER`]          = true,
    [`WEAPON_BAT`]             = true,
    [`WEAPON_HAMMER`]          = true,
    [`WEAPON_MACHETE`]         = true,
    [`WEAPON_HATCHET`]         = true,
    [`WEAPON_KNUCKLE`]         = true,
    [`WEAPON_NIGHTSTICK`]      = true,
    [`WEAPON_GOLFCLUB`]        = true,
    [`WEAPON_BOTTLE`]          = true,
    [`WEAPON_CROWBAR`]         = true,
    [`WEAPON_FLASHLIGHT`]      = true,
    [`weapon_poolcue`]         = true,
    [`weapon_wrench`]          = true,

    -- Custom weapons (Blue Haven custom weapon resources — carried over
    -- from the original NPC config, these are real items players carry)
    [`weapon_ak47`]            = true,
    [`weapon_m70`]             = true,
    [`weapon_de`]              = true,
    [`weapon_fnx45`]           = true,
    [`weapon_glock17`]         = true,
    [`weapon_m4`]              = true,
    [`weapon_m9`]              = true,
    [`weapon_m1911`]           = true,
    [`weapon_uzi`]             = true,
    [`weapon_mac10`]           = true,
    [`weapon_mp9`]             = true,
    [`weapon_mossberg`]        = true,
    [`weapon_remington`]       = true,
    [`weapon_scarh`]           = true,
    [`weapon_shiv`]            = true,
    [`weapon_katana`]          = true,
    [`weapon_sledgehammer`]    = true,
    [`weapon_ar15`]            = true,
    [`weapon_mk14`]            = true,
    [`weapon_huntingrifle`]    = true,
    [`weapon_m110`]            = true,
    [`weapon_hk416`]           = true,
}

--------------------------------------------------------------------
-- PLAYER ROBBERY (cuffed / ziptied / hands-up / unconscious / dead)
--------------------------------------------------------------------
Config.PlayerRobbery = {

    -- Master switch. Set false to fully disable player robbery — useful
    -- while running a smaller server on NPC robbery alone. The qb-target
    -- option simply never registers, and the server event is rejected too
    -- (so a spoofed client call can't bypass it).
    Enabled = true,

    TargetDistance = 2.0,   -- metres — how close to show the target option

    RobAnimation = {
        dict     = 'mp_am_hold_up',
        clip     = 'holdup_victim_20s',
        flag     = 49,      -- loop + upper-body blend
        duration = 3500,    -- ms before inventory opens
    },

    RobCooldown = 5000,     -- ms a robber must wait between rob attempts

    -- p_policejob restraint statebag keys. Run /rob_debugstate (admin/F8,
    -- unrestricted) near a cuffed player to verify the exact key names on
    -- your build, then update here if they differ. Set either to nil to
    -- disable that specific check.
    PPoliceStates = {
        cuffed  = 'isHandcuffed',
        ziptied = 'isZiptied',
    },

    -- qs-inventory sets LocalPlayer.state:set('qs_handsup', true, true)
    -- when a player uses the built-in /handsup (Config.Handsup = true in
    -- qs-inventory). Also mirrored to this same key by handsup.lua (your
    -- qb-smallresources hands-up command) for compatibility.
    QSHandsUpState = 'qs_handsup',

    -- Separate statebag for rpemotes-reborn's hands-up, mirrored from its
    -- exports['rpemotes-reborn']:IsPlayerInHandsUp() export by the bridge
    -- thread in client/main.lua. Kept as its own key rather than also
    -- writing into QSHandsUpState so the two sources can never race or
    -- overwrite each other if a player has both available.
    RPEmotesHandsUpState = 'rpemotes_handsup',

    -- osp-ambulance statebag keys. Set either to nil to disable.
    OSPStates = {
        unconscious = 'isUnconscious',
        dead        = 'isDead',
    },
}

--------------------------------------------------------------------
-- NPC ROBBERY & HOSTAGE
--------------------------------------------------------------------
Config.NPCRobbery = {

    -- Master switch. Set false to fully disable NPC robbery/hostage
    -- entirely — the qb-target option simply never registers, and the
    -- loot/police-count server events are rejected too.
    Enabled = true,

    -- Per-action switches. All default true. Set any to false to remove
    -- just that option from the menu (e.g. Actions.hostage = false to
    -- keep robbery but drop hostage-taking). A disabled action simply
    -- doesn't appear in the menu — nothing else needs to change.
    Actions = {
        kneel   = true,
        money   = true,
        follow  = true,
        hostage = true,
    },

    TargetDistance = 2.5,
    TargetIcon     = 'fas fa-hand',
    TargetLabel    = 'Threaten',

    ResistChance = 0.15,
    NPCResistWeapons = {
        `WEAPON_PISTOL`, `WEAPON_COMBATPISTOL`, `WEAPON_KNIFE`,
    },

    FollowDistance  = 2.0,
    FollowSpeedWalk = 1.3,
    FollowSpeedRun  = 2.0,
    FollowTimeoutMs = 90000,

    KneelAutoLeaveSeconds = 15,
    PostMoneyLeaveSeconds = 6,
    CooldownSameNPCMs     = 10 * 60 * 1000,
    GlobalCooldownMs      = 20 * 1000,
    MaxControlledNPCs     = 3,

    Hostage = {
        -- These are raw GTA control IDs read via IsControlJustPressed, NOT
        -- exclusive key claims — FiveM doesn't reserve a control for one
        -- resource. If another script on your server (qs-inventory's own
        -- holster feature is a common one) is ALSO bound to the same raw
        -- control, both will fire on the same keypress. Check your other
        -- resources for anything bound to these before relying on them.
        -- killKey defaults to X (73) instead of the more commonly-claimed
        -- G (47, often used for weapon holstering) for this reason.
        releaseKey = 38, -- E
        killKey    = 73, -- X

        perpDict   = 'anim@gangops@hostage@',
        perpAnim   = 'perp_idle',
        victimDict = 'anim@gangops@hostage@',
        victimAnim = 'victim_idle',

        attach = { bone = 0, x = -0.24, y = 0.11, z = 0.0, xr = 0.5, yr = 0.5, zr = 0.0 },
    },

    BlacklistedModels = {
        `mp_m_shopkeep_01`, `s_f_y_shop_low`, `s_f_y_shop_mid`, `s_f_m_shop_high`,
        `s_m_y_ammucity_01`, `s_m_m_linecook`,
        `s_m_m_security_01`, `s_m_m_highsec_01`, `s_m_m_highsec_02`, `s_m_m_bouncer_01`,
        `s_m_m_prisguard_01`, `s_m_m_armoured_01`, `s_m_m_armoured_02`,
        `s_m_y_cop_01`, `s_m_y_sheriff_01`, `s_m_y_hwaycop_01`,
        `s_m_m_paramedic_01`, `s_m_y_fireman_01`,
        `s_m_m_autoshop_01`, `s_m_m_autoshop_02`, `s_m_y_xmech_01`, `s_m_y_xmech_02_mp`,
        `cs_lifeinvad_01`,
    },

    BlacklistedRelGroups = {
        `COP`, `SECURITY_GUARD`, `FIREMAN`, `MEDIC`,
    },

    Loot = {
        money = { chance = 65, min = 50, max = 250 },
        items = {
            { name = 'phone', chance = 8, min = 1, max = 1 },
        }
    },
    LootProp        = `prop_cs_cashenvelope`,
    LootPickupRange = 1.5,

    -- Set above 0 to require that many on-duty police online before a
    -- robbery/hostage interaction can be started.
    MinPolice  = 0,
    PoliceJobs = { 'police' },

    -- How money loot is paid out. 'black_money' gives a plain qs-inventory
    -- item with no metadata — quantity IS the dollar amount (1 unit = $1),
    -- matching a no-meta black_money item setup. 'cash' instead pays out
    -- as clean QBCore money via CashAccount below.
    MoneyType   = 'black_money',  -- 'black_money' | 'cash'
    CashAccount = 'cash',         -- QBCore money type used when MoneyType = 'cash'
    BlackMoneyItem = 'black_money', -- qs-inventory item name used when MoneyType = 'black_money'
}

--------------------------------------------------------------------
-- DISPATCH (ps-dispatch only — used by the NPC subsystem)
--------------------------------------------------------------------
Config.Dispatch = {
    Enabled = true,

    Robbery = {
        dispatchCode = '10-64',
        title   = 'ASSAULT',
        message = 'Civilian reporting a robbery',
        sprite  = 431, colour = 3, scale = 1.2, length = 5,
        jobs    = { 'police' },
    },
    Hostage = {
        dispatchCode = '10-66',
        title   = 'HOSTAGE SITUATION',
        message = 'A hostage situation is in progress',
        sprite  = 161, colour = 1, scale = 1.4, length = 8,
        jobs    = { 'police' },
    },
    Execution = {
        dispatchCode = '10-71',
        title   = 'SHOTS FIRED',
        message = 'Reports of a person executed in the street',
        sprite  = 161, colour = 1, scale = 1.4, length = 8,
        jobs    = { 'police' },
    },
}

--------------------------------------------------------------------
-- DISCORD WEBHOOK (shared — logs both player robberies and NPC interactions)
--------------------------------------------------------------------
Config.Webhook = {
    url       = '', -- paste your discord webhook here
    username  = 'Blue Haven Robbery',
    avatar    = '',
    serverTag = 'Blue Haven',
}
