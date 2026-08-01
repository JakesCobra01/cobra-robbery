--======================================================================
-- cobra-robbery / client/npc.lua
--
-- NPC robbery + hostage interaction, merged from the standalone
-- cobra-hostage resource to save on resource count. Notify, QBCore, and
-- HasAllowedWeapon are defined once in client/main.lua and shared here.
--
-- Eligibility to interact is decided purely by: (a) proximity via
-- qb-target, (b) ped passes blacklist/state checks, (c) player has ANY
-- weapon from the shared Config.AllowedWeapons equipped. There is no
-- "is the player aiming" check, so melee weapons behave exactly like
-- firearms.
--======================================================================

local cfg = Config.NPCRobbery

local function dprint(fmt, ...)
    if Config.Debug then
        print(('[cobra-robbery][npc] ' .. fmt):format(...))
    end
end

--======================================================================
-- LOOKUP SETS
--======================================================================

local function toSet(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

local NPCResistWeapons   = cfg.NPCResistWeapons
local BlacklistedModels  = toSet(cfg.BlacklistedModels)
local BlacklistedRelGrps = toSet(cfg.BlacklistedRelGroups)

--======================================================================
-- POLICE GATING
--======================================================================

local function meetsPoliceRequirement()
    if not cfg.MinPolice or cfg.MinPolice <= 0 then return true end

    local count = nil

    if hasOxLib then
        local ok, result = pcall(function()
            return lib.callback.await('cobra_hostage:server:getPoliceCount', false)
        end)
        if ok then count = tonumber(result) end
    end

    if not count and QBCore and QBCore.Functions and QBCore.Functions.TriggerCallback then
        local done = false
        QBCore.Functions.TriggerCallback('cobra_hostage:server:getPoliceCount', function(c)
            count = tonumber(c) or 0
            done = true
        end)
        local waited = 0
        while not done and waited < 3000 do
            Wait(10)
            waited = waited + 10
        end
    end

    count = count or 0
    return count >= cfg.MinPolice
end

--======================================================================
-- STATE
--======================================================================

local controlled       = {}   -- [pedHandle] = { state = 'kneeling'|'following'|'hostage' }
local pedCooldowns      = {}  -- [pedHandle] = GetGameTimer() expiry

-- Entries here are never removed once expired, only overwritten if that
-- same ped is interacted with again. Over a long session, GTA recycles
-- entity handles — an old expired entry can end up matching a brand new,
-- unrelated ped that happens to get assigned the same handle number,
-- silently making it un-interactable for no visible reason. Periodic
-- pruning closes that window.
CreateThread(function()
    while true do
        Wait(60000)
        local now = GetGameTimer()
        for ped, expiry in pairs(pedCooldowns) do
            if expiry <= now then
                pedCooldowns[ped] = nil
            end
        end
    end
end)
local controlledCount   = 0
local lastGlobalAttempt = 0
local menuOpen          = false
local menuOpenedAt      = 0

-- Watchdog: if menuOpen is ever left stuck true (e.g. an uncaught error
-- mid-loop in runMenu, or any future bug that skips closeMenu()), every
-- future interaction is silently blocked forever by startInteraction's
-- very first check — exactly matching "works for a while then stops".
-- No legitimate menu session should ever take this long, so force-reset
-- if one somehow does.
CreateThread(function()
    while true do
        Wait(5000)
        if menuOpen and (GetGameTimer() - menuOpenedAt) > 60000 then
            if Config.Debug then
                print('[cobra-robbery] ^3WARNING: menuOpen was stuck true for 60s+, force-resetting^0')
            end
            menuOpen = false
            SendNUIMessage({ action = 'close' })
        end
    end
end)

--======================================================================
-- ELIGIBILITY
--======================================================================

local function passesBaseChecks(ped)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return false end
    if IsPedAPlayer(ped) then return false end
    if not IsPedHuman(ped) then return false end
    if IsPedDeadOrDying(ped, true) then return false end

    local model = GetEntityModel(ped)
    if BlacklistedModels[model] then return false end

    local relGroup = GetPedRelationshipGroupHash(ped)
    if BlacklistedRelGrps[relGroup] then return false end

    return true
end

-- Decides whether the qb-target prompt should show at all for this ped,
-- given its current control state. Already-controlled peds (kneeling /
-- following) stay targetable so you can escalate to hostage or walk
-- away cleanly — hostage peds are excluded here because they're handled
-- entirely through the direct release/execute hotkeys, not a menu.
local function isEligiblePed(ped)
    if not passesBaseChecks(ped) then return false end

    local state = controlled[ped] and controlled[ped].state

    if state == 'hostage' then
        return false
    elseif state == 'kneeling' or state == 'following' then
        return HasAllowedWeapon()
    end

    if IsPedInAnyVehicle(ped, false) then return false end

    local cd = pedCooldowns[ped]
    if cd and cd > GetGameTimer() then return false end

    return HasAllowedWeapon()
end

--======================================================================
-- DISPATCH BRIDGE (defined in client/dispatch.lua)
--======================================================================

local function triggerCobraDispatch(kind, ped)
    if not Config.Dispatch.Enabled then return end
    local coords = GetEntityCoords(ped)
    if type(CobraDispatchAlert) == 'function' then
        CobraDispatchAlert(kind, coords)
    end
end

--======================================================================
-- NUI MENU (driven entirely by key polling — no mouse / NUI focus)
--======================================================================

local function sendNui(payload)
    SendNUIMessage(payload)
end

-- Maps common GTA control IDs to their default keyboard label, for display
-- in the hostage hint UI. Falls back to a generic "KEY n" if the server
-- owner has remapped Config.NPCRobbery.Hostage.releaseKey/killKey to
-- something not in this list.
local CONTROL_KEY_LABELS = {
    [38]  = 'E',
    [47]  = 'G',
    [75]  = 'F',
    [73]  = 'X',
    [29]  = 'Z',
    [44]  = 'Q',
    [20]  = 'TAB',
    [194] = 'BACKSPACE',
    [177] = 'BACKSPACE',
    [22]  = 'SPACE',
    [191] = 'ENTER',
}

local function keyLabelFor(controlId)
    return CONTROL_KEY_LABELS[controlId] or ('KEY ' .. tostring(controlId))
end

local function closeMenu()
    menuOpen = false
    sendNui({ action = 'close' })
end

local function disableMenuControls()
    DisableControlAction(0, 30, true) -- move LR
    DisableControlAction(0, 31, true) -- move FB
    DisableControlAction(0, 21, true) -- sprint
    DisableControlAction(0, 22, true) -- jump
    DisableControlAction(0, 24, true) -- attack
    DisableControlAction(0, 25, true) -- aim
end

-- Returns the key of the selected option, or nil if cancelled. The menu
-- tracks the ped's world position every frame and supports both arrow
-- keys and mouse scroll wheel.
local function runMenu(ped, title, hint, optionLabels)
    menuOpen = true
    menuOpenedAt = GetGameTimer()
    local index = 1
    local total = #optionLabels

    local function currentScreenPos()
        local coords = GetEntityCoords(ped)
        local ok, sx, sy = GetScreenCoordFromWorldCoord(coords.x, coords.y, coords.z + 0.6)
        if not ok then return 0.5, 0.5 end
        return sx, sy
    end

    local sx, sy = currentScreenPos()
    sendNui({ action = 'open', title = title, hint = hint, options = optionLabels, index = index, x = sx, y = sy })

    while menuOpen do
        Wait(0)
        disableMenuControls()

        if not DoesEntityExist(ped) or IsPedDeadOrDying(ped, true) then
            closeMenu()
            Notify(_L('npc_fled'), 'error')
            return nil
        end

        local dist = #(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId()))
        if dist > (cfg.TargetDistance + 1.5) then
            closeMenu()
            Notify(_L('too_far'), 'error')
            return nil
        end

        local nsx, nsy = currentScreenPos()
        sendNui({ action = 'move', x = nsx, y = nsy })

        if IsControlJustPressed(0, 172) or IsControlJustPressed(0, 15) then -- Up / scroll up
            index = index - 1
            if index < 1 then index = total end
            sendNui({ action = 'setIndex', index = index })
        elseif IsControlJustPressed(0, 173) or IsControlJustPressed(0, 14) then -- Down / scroll down
            index = index + 1
            if index > total then index = 1 end
            sendNui({ action = 'setIndex', index = index })
        elseif IsControlJustPressed(0, 38) then -- E confirm
            closeMenu()
            return index
        elseif IsControlJustPressed(0, 194) or IsControlJustPressed(0, 177) then -- Backspace cancel
            closeMenu()
            return nil
        end
    end

    return nil
end

--======================================================================
-- MENU HOLD
--
-- THE FIX for "ped runs away before you can pick a menu option": GTA's
-- ambient peds autonomously flee as soon as they perceive a nearby
-- player brandishing ANY weapon (melee included — this isn't gun-
-- specific, vanilla civilians are scared of knives too). Every action
-- function (doKneel, doGiveMoney, etc.) already called
-- SetBlockingOfNonTemporaryEvents to suppress that, but only AFTER the
-- player picked an option — leaving the entire menu-browsing window
-- with no suppression at all, so the ped fled mid-decision and the
-- menu's own "too far" check closed it before a selection could land.
--
-- Fix: suppress the flee response the moment the menu opens, and only
-- let it resume if the player cancels/walks away/picks Leave.
--======================================================================

-- THE FIX for "ped walks/runs away right after you select Threaten":
-- SetBlockingOfNonTemporaryEvents only suppresses the ped's reaction to
-- NON-temporary events. The "scared of a nearby weapon" response is
-- actually a temporary (shocking) event in GTA's AI event system, so that
-- native does nothing to stop it. FreezeEntityPosition stops movement
-- unconditionally, regardless of which event category is driving it.
local function holdPedForMenu(ped)
    ClearPedTasksImmediately(ped)
    SetBlockingOfNonTemporaryEvents(ped, true)
    FreezeEntityPosition(ped, true)
    TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_HANDS_UP', 0, true)
end

-- Only actually releases the ped if no real action (kneel/follow/hostage)
-- has taken over in the meantime — those manage their own state already.
local function releasePedFromMenuHold(ped, fleeAfter)
    if not DoesEntityExist(ped) then return end
    if controlled[ped] then return end

    FreezeEntityPosition(ped, false)
    SetBlockingOfNonTemporaryEvents(ped, false)
    ClearPedTasksImmediately(ped)

    if fleeAfter then
        TaskSmartFleePed(ped, PlayerPedId(), 50.0, -1, false, false)
    end
end

--======================================================================
-- LOOT
--======================================================================

local function rollLoot()
    local loot = { money = 0, items = {} }

    local moneyCfg = cfg.Loot.money
    if moneyCfg and math.random(1, 100) <= moneyCfg.chance then
        loot.money = math.random(moneyCfg.min, moneyCfg.max)
    end

    for _, item in ipairs(cfg.Loot.items or {}) do
        if math.random(1, 100) <= item.chance then
            table.insert(loot.items, { name = item.name, amount = math.random(item.min, item.max) })
        end
    end

    return loot
end

-- Drops a physical loot prop on the ground and registers a one-shot
-- qb-target pickup option on it ("drop-on-ground loot"), rather than an
-- instant give.
local function dropLoot(ped)
    local loot = rollLoot()
    local coords = GetEntityCoords(ped)

    local prop = CreateObject(cfg.LootProp, coords.x, coords.y, coords.z - 0.9, true, true, false)
    PlaceObjectOnGroundProperly(prop)
    FreezeEntityPosition(prop, true)

    local collected = false

    local function collect()
        if collected then return end
        collected = true
        TriggerServerEvent('cobra_hostage:server:giveLoot', loot)
        if DoesEntityExist(prop) then
            pcall(function() exports['qb-target']:RemoveTargetEntity(prop) end)
            DeleteEntity(prop)
        end
    end

    exports['qb-target']:AddTargetEntity(prop, {
        options = {
            {
                icon = 'fas fa-hand-holding-dollar',
                label = _L('loot_pickup_hint'),
                distance = cfg.LootPickupRange,
                action = collect,
            },
        },
        distance = cfg.LootPickupRange,
    })

    SetTimeout(120000, function()
        if not collected and DoesEntityExist(prop) then
            pcall(function() exports['qb-target']:RemoveTargetEntity(prop) end)
            DeleteEntity(prop)
        end
    end)
end

--======================================================================
-- ACTIONS
--======================================================================

local function releaseControlOfPed(ped, immediateFlee)
    if controlled[ped] then
        controlled[ped] = nil
        controlledCount = math.max(0, controlledCount - 1)
    end
    pedCooldowns[ped] = GetGameTimer() + cfg.CooldownSameNPCMs

    if immediateFlee and DoesEntityExist(ped) then
        ClearPedTasksImmediately(ped)
        TaskSmartFleePed(ped, PlayerPedId(), 100.0, -1, false, false)
    end
end

local function doResist(ped)
    Notify(_L('npc_resisted'), 'error')

    SetBlockingOfNonTemporaryEvents(ped, false)
    ClearPedTasksImmediately(ped)

    local w = NPCResistWeapons[math.random(#NPCResistWeapons)]
    GiveWeaponToPed(ped, w, 250, false, true)
    SetPedCombatAttributes(ped, 46, true)
    SetPedCombatAbility(ped, 1)
    TaskCombatPed(ped, PlayerPedId(), 0, 16)

    pedCooldowns[ped] = GetGameTimer() + cfg.CooldownSameNPCMs
    lastGlobalAttempt = GetGameTimer()
end

-- Listens for the configured release/execute hotkeys while this specific
-- ped is held hostage, instead of re-opening a target menu (which
-- wouldn't make sense for a ped physically attached to you).
local function watchHostageHotkeys(ped, doReleaseHostage, doExecuteHostage)
    CreateThread(function()
        while controlled[ped] and controlled[ped].state == 'hostage' do
            Wait(0)

            if not DoesEntityExist(ped) then
                sendNui({ action = 'hostageHint', show = false })
                releaseControlOfPed(ped, false)
                break
            end

            if not menuOpen then
                if IsControlJustPressed(0, cfg.Hostage.releaseKey) then
                    if Config.Debug then
                        print(('[cobra-robbery] release hotkey (control %d) detected — calling doReleaseHostage'):format(cfg.Hostage.releaseKey))
                    end
                    doReleaseHostage(ped)
                    break
                elseif IsControlJustPressed(0, cfg.Hostage.killKey) then
                    if Config.Debug then
                        print(('[cobra-robbery] execute hotkey (control %d) detected — calling doExecuteHostage'):format(cfg.Hostage.killKey))
                    end
                    doExecuteHostage(ped)
                    break
                end
            end
        end
    end)
end

local function doKneel(ped)
    controlled[ped] = { state = 'kneeling' }
    controlledCount = controlledCount + 1

    ClearPedTasksImmediately(ped)
    SetPedFleeAttributes(ped, 0, false)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_HANDS_UP', 0, true)

    Notify(_L('npc_kneeling'), 'success')
    triggerCobraDispatch('Robbery', ped)

    SetTimeout(cfg.KneelAutoLeaveSeconds * 1000, function()
        if controlled[ped] and controlled[ped].state == 'kneeling' then
            releaseControlOfPed(ped, true)
        end
    end)
end

local function doGiveMoney(ped)
    ClearPedTasksImmediately(ped)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_HANDS_UP', 0, true)

    dropLoot(ped)
    Notify(_L('loot_dropped'), 'success')
    triggerCobraDispatch('Robbery', ped)

    pedCooldowns[ped] = GetGameTimer() + cfg.CooldownSameNPCMs
    lastGlobalAttempt = GetGameTimer()

    SetTimeout(cfg.PostMoneyLeaveSeconds * 1000, function()
        if DoesEntityExist(ped) and not controlled[ped] then
            ClearPedTasksImmediately(ped)
            TaskSmartFleePed(ped, PlayerPedId(), 100.0, -1, false, false)
        end
    end)
end

local function doFollow(ped)
    controlled[ped] = { state = 'following' }
    controlledCount = controlledCount + 1

    ClearPedTasksImmediately(ped)
    SetBlockingOfNonTemporaryEvents(ped, true)
    Notify(_L('npc_following'), 'success')
    triggerCobraDispatch('Robbery', ped)

    CreateThread(function()
        local startedAt = GetGameTimer()
        while controlled[ped] and controlled[ped].state == 'following' do
            Wait(500)
            if not DoesEntityExist(ped) then
                releaseControlOfPed(ped, false)
                break
            end

            local playerPed = PlayerPedId()
            local dist = #(GetEntityCoords(ped) - GetEntityCoords(playerPed))
            if dist > (cfg.FollowDistance + 1.0) then
                local speed = GetEntitySpeed(playerPed) > 3.0 and cfg.FollowSpeedRun or cfg.FollowSpeedWalk
                TaskGoToEntity(ped, playerPed, -1, cfg.FollowDistance, speed, 1073741824, 0)
            end

            if (GetGameTimer() - startedAt) > cfg.FollowTimeoutMs then
                releaseControlOfPed(ped, false)
                break
            end
        end
    end)
end

local function doReleaseHostage(ped)
    DetachEntity(ped, true, false)
    SetEntityInvincible(ped, false)
    ClearPedTasksImmediately(ped)
    TaskSmartFleePed(ped, PlayerPedId(), 100.0, -1, false, false)

    sendNui({ action = 'hostageHint', show = false })
    Notify(_L('hostage_released'), 'success')
    releaseControlOfPed(ped, false)
end

local function doExecuteHostage(ped)
    DetachEntity(ped, true, false)
    SetEntityInvincible(ped, false)
    SetEntityHealth(ped, 0)

    sendNui({ action = 'hostageHint', show = false })
    Notify(_L('hostage_executed'), 'error')
    triggerCobraDispatch('Execution', ped)
    releaseControlOfPed(ped, true)
end

local function doTakeHostage(ped)
    -- Escalating from kneeling/following already incremented controlledCount
    -- once for this ped — only count it again if it's genuinely fresh, or
    -- every escalation silently inflates the counter with no way back down.
    if not controlled[ped] then
        controlledCount = controlledCount + 1
    end
    controlled[ped] = { state = 'hostage' }

    local playerPed = PlayerPedId()
    ClearPedTasksImmediately(ped)

    RequestAnimDict(cfg.Hostage.victimDict)
    local waited = 0
    while not HasAnimDictLoaded(cfg.Hostage.victimDict) and waited < 2000 do
        Wait(10)
        waited = waited + 10
    end
    TaskPlayAnim(ped, cfg.Hostage.victimDict, cfg.Hostage.victimAnim, 8.0, -8.0, -1, 1, 0, false, false, false)

    local a = cfg.Hostage.attach
    AttachEntityToEntity(ped, playerPed, GetPedBoneIndex(playerPed, a.bone),
        a.x, a.y, a.z, a.xr, a.yr, a.zr, false, false, false, false, 2, true)
    SetEntityInvincible(ped, true)

    Notify(_L('hostage_taken'), 'success')
    triggerCobraDispatch('Hostage', ped)

    sendNui({
        action = 'hostageHint',
        show = true,
        releaseKey = keyLabelFor(cfg.Hostage.releaseKey),
        killKey = keyLabelFor(cfg.Hostage.killKey),
    })

    watchHostageHotkeys(ped, doReleaseHostage, doExecuteHostage)
end

--======================================================================
-- MENU FLOW
--======================================================================

local OPTION_DEFS = {
    kneel   = { key = 'kneel',   label = _L('opt_kneel') },
    money   = { key = 'money',   label = _L('opt_money') },
    follow  = { key = 'follow',  label = _L('opt_follow') },
    hostage = { key = 'hostage', label = _L('opt_hostage') },
    leave   = { key = 'leave',   label = _L('opt_leave') },
}

-- Hostage state never reaches this menu (see isEligiblePed) — release/
-- execute are handled by watchHostageHotkeys instead.
local function buildOptionsForPed(ped)
    local state = controlled[ped] and controlled[ped].state or nil
    local actions = cfg.Actions or {}

    local opts = {}

    if state == 'kneeling' or state == 'following' then
        if actions.hostage ~= false then table.insert(opts, OPTION_DEFS.hostage) end
    else
        if actions.kneel   ~= false then table.insert(opts, OPTION_DEFS.kneel) end
        if actions.money   ~= false then table.insert(opts, OPTION_DEFS.money) end
        if actions.follow  ~= false then table.insert(opts, OPTION_DEFS.follow) end
        if actions.hostage ~= false then table.insert(opts, OPTION_DEFS.hostage) end
    end

    table.insert(opts, OPTION_DEFS.leave)
    return opts, _L('title_threaten')
end

local function attemptFirstContactAction(ped, fn)
    -- Release the menu-hold freeze; whichever action runs from here manages
    -- its own movement/state (or lack thereof) from this point on.
    FreezeEntityPosition(ped, false)

    if not controlled[ped] then
        if math.random() < cfg.ResistChance then
            doResist(ped)
            return
        end
    end
    fn(ped)
end

local function handleMenuSelect(ped, key)
    if key == 'kneel' then
        attemptFirstContactAction(ped, doKneel)
    elseif key == 'money' then
        attemptFirstContactAction(ped, doGiveMoney)
    elseif key == 'follow' then
        attemptFirstContactAction(ped, doFollow)
    elseif key == 'hostage' then
        attemptFirstContactAction(ped, doTakeHostage)
    end
end

local function startInteraction(ped)
    if menuOpen then return end

    if (GetGameTimer() - lastGlobalAttempt) < cfg.GlobalCooldownMs then
        Notify(_L('on_cooldown'), 'error')
        return
    end

    if not controlled[ped] and controlledCount >= cfg.MaxControlledNPCs then
        Notify(_L('max_controlled'), 'error')
        return
    end

    if not meetsPoliceRequirement() then
        Notify(_L('not_enough_police'), 'error')
        return
    end

    local options, title = buildOptionsForPed(ped)
    local labels = {}
    for _, o in ipairs(options) do table.insert(labels, o.label) end

    holdPedForMenu(ped)

    local selectedIndex = runMenu(ped, title, _L('hint_default'), labels)
    if not selectedIndex then
        releasePedFromMenuHold(ped, true) -- cancelled / walked too far — let them flee, they were just threatened
        return
    end

    local selected = options[selectedIndex]
    if not selected then
        releasePedFromMenuHold(ped, true)
        return
    end

    if selected.key == 'leave' then
        -- BUGFIX: releasePedFromMenuHold() refuses to touch a ped that's
        -- already controlled (kneeling/following) — that guard exists so
        -- cancelling/walking away from the menu doesn't accidentally drop
        -- control the player never asked to give up. But that same guard
        -- made an EXPLICIT "Leave" selection a silent no-op for kneeling/
        -- following peds: the menu closed, yet the ped stayed under
        -- control until its own timeout. An explicit Leave should actually
        -- let them go, the same way the natural kneel/follow timeouts do.
        if controlled[ped] then
            releaseControlOfPed(ped, true)
        else
            releasePedFromMenuHold(ped, true)
        end
    else
        handleMenuSelect(ped, selected.key) -- these set their own scenario/state, overriding the hold
    end
end

--======================================================================
-- QB-TARGET REGISTRATION
--
-- IMPORTANT: AddGlobalPed registers into qb-target's OWN internal memory,
-- not ours. If qb-target is ever restarted independently after this
-- resource has already started (admin restart, crash-recovery, anything
-- triggering it) its internal registry resets to empty — but cobra-
-- robbery has no way of knowing that happened, and a one-shot
-- registration at our own startup is gone forever with no error, no
-- console message, nothing. Targeting just silently stops working until
-- cobra-robbery itself is also restarted.
--
-- Fix: registration is wrapped in a function and re-run both at our own
-- startup AND every time qb-target's own onResourceStart fires — so a
-- qb-target restart self-heals our target option instead of permanently
-- losing it.
--======================================================================

local function registerNpcTarget()
    if not cfg.Enabled then
        if Config.Debug then
            print('[cobra-robbery] NPC robbery disabled via Config.NPCRobbery.Enabled — skipping target registration')
        end
        return
    end

    if GetResourceState('qb-target') ~= 'started' then
        if Config.Debug then
            print('[cobra-robbery] ^3registerNpcTarget called but qb-target is not started — skipping^0')
        end
        return
    end

    exports['qb-target']:AddGlobalPed({
        options = {
            {
                icon = cfg.TargetIcon,
                label = cfg.TargetLabel,
                canInteract = function(entity, distance, data)
                    if distance > cfg.TargetDistance then return false end
                    return isEligiblePed(entity)
                end,
                action = function(entity)
                    startInteraction(entity)
                end,
            },
        },
        distance = cfg.TargetDistance,
    })

    dprint('qb-target global ped option registered')
end

-- Initial registration at our own startup.
CreateThread(function()
    local waited = 0
    while GetResourceState('qb-target') ~= 'started' and waited < 30000 do
        Wait(100)
        waited = waited + 100
    end

    if GetResourceState('qb-target') ~= 'started' then
        print('[cobra-robbery] ^1ERROR: qb-target never started — NPC robbery option will not register^0')
        return
    end

    registerNpcTarget()
end)

-- Self-heal: re-register any time qb-target itself (re)starts, including
-- well after our own resource is already running.
AddEventHandler('onResourceStart', function(resName)
    if resName ~= 'qb-target' then return end

    -- Small delay so qb-target's own startup has fully completed before
    -- we call back into its exports.
    SetTimeout(500, function()
        if Config.Debug then
            print('[cobra-robbery] Detected qb-target restart — re-registering NPC target option')
        end
        registerNpcTarget()
    end)
end)

-- Heartbeat: re-register periodically regardless of any restart event.
-- onResourceStart only catches a full qb-target restart — it can't catch
-- every possible way a registration could silently go stale (e.g. the
-- same class of per-frame data-race the original script's own changelog
-- documented for AddTargetEntity). qb-target's own documentation states
-- repeated AddGlobalPed calls merge rather than replace existing options,
-- so calling this again periodically is safe and closes that gap without
-- needing to know the exact internal cause.
CreateThread(function()
    while true do
        Wait(3 * 60 * 1000) -- 3 minutes
        if cfg.Enabled and GetResourceState('qb-target') == 'started' then
            registerNpcTarget()
        end
    end
end)

--======================================================================
-- DEBUG COMMAND (unrestricted — works from F8 console too)
--======================================================================

RegisterCommand('rob_debugnpc', function()
    print('[cobra-robbery][npc] ── debug dump ──')
    print(('  Config.NPCRobbery.Enabled: %s'):format(tostring(cfg.Enabled)))
    print(('  qb-target resource state: %s'):format(GetResourceState('qb-target')))

    local myPed    = PlayerPedId()
    local myCoords = GetEntityCoords(myPed)
    local closest, closestDist = nil, 9999.0

    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= myPed and not IsPedAPlayer(ped) then
            local dist = #(myCoords - GetEntityCoords(ped))
            if dist < closestDist then
                closestDist = dist
                closest = ped
            end
        end
    end

    if not closest then
        print('  No nearby non-player peds found.')
        return
    end

    print(('  Nearest NPC ped: handle %d, %.2fm away'):format(closest, closestDist))
    print(('  DoesEntityExist: %s'):format(tostring(DoesEntityExist(closest))))
    print(('  IsPedHuman: %s'):format(tostring(IsPedHuman(closest))))
    print(('  IsPedDeadOrDying: %s'):format(tostring(IsPedDeadOrDying(closest, true))))
    print(('  IsPedInAnyVehicle: %s'):format(tostring(IsPedInAnyVehicle(closest, false))))

    local model = GetEntityModel(closest)
    print(('  Model hash: %s | blacklisted: %s'):format(tostring(model), tostring(BlacklistedModels[model] == true)))

    local relGroup = GetPedRelationshipGroupHash(closest)
    print(('  RelGroup hash: %s | blacklisted: %s'):format(tostring(relGroup), tostring(BlacklistedRelGrps[relGroup] == true)))

    local cd = pedCooldowns[closest]
    print(('  On cooldown: %s'):format(tostring(cd and cd > GetGameTimer())))

    print(('  Equipped weapon hash: %s'):format(tostring(GetSelectedPedWeapon(myPed))))
    print(('  HasAllowedWeapon(): %s'):format(tostring(HasAllowedWeapon())))

    print(('  controlled[ped] state: %s'):format(tostring(controlled[closest] and controlled[closest].state or 'none')))
    print(('  controlledCount: %d / MaxControlledNPCs: %d'):format(controlledCount, cfg.MaxControlledNPCs))

    local eligible = isEligiblePed(closest)
    print(('  >>> isEligiblePed() FINAL RESULT: %s'):format(tostring(eligible)))
    print('  NOTE: this calls our eligibility logic DIRECTLY — it does NOT')
    print('  confirm qb-target is actually invoking it. If this says true')
    print('  but no prompt shows in-game, the registration itself may be')
    print('  stale; it self-heals within 3 minutes via the heartbeat, or')
    print('  restart cobra-robbery to force it immediately.')
    print('[cobra-robbery][npc] ── end debug dump ──')
end, false)

--======================================================================
-- CLEANUP
--======================================================================

AddEventHandler('onResourceStop', function(resName)
    if resName ~= GetCurrentResourceName() then return end
    sendNui({ action = 'close' })
    sendNui({ action = 'hostageHint', show = false })
    for ped, _ in pairs(controlled) do
        if DoesEntityExist(ped) then
            DetachEntity(ped, true, false)
            SetEntityInvincible(ped, false)
            ClearPedTasksImmediately(ped)
        end
    end
end)
