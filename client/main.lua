--[[---------------------------------------------------------------------------
    cobra-robbery | client/main.lua  v2.0.0
    Cobra Development

    Player robbery (cuffed / ziptied / hands-up / unconscious / dead).
    Also hosts the shared bootstrap (QBCore, ox_lib detection, Notify,
    HasAllowedWeapon) used by client/npc.lua and client/dispatch.lua —
    load order in fxmanifest.lua keeps this file first.

    Restraint detection order:
      1. p_policejob  — isHandcuffed statebag
      2. p_policejob  — isZiptied statebag
      3. qs-inventory — qs_handsup statebag  (built-in /handsup command)
      4. osp-ambulance — isUnconscious statebag
      5. osp-ambulance — isDead statebag

    v2.0.0 — ROOT CAUSE FIX for "Rob Player option never appears, even
    after the v1.4.0 AddGlobalPlayer fix":
      Both `exports['qb-core']:GetCoreObject()` and the qb-target
      `AddGlobalPlayer` registration used to run as bare top-level calls
      with no pcall and no "wait until started" guard. If qb-core or
      qb-target hadn't fully finished starting by the exact tick this
      script's top level ran (a real race on busy server starts / after
      a restart), the export call throws — and because nothing here was
      wrapped in pcall, that uncaught error stops the rest of the chunk
      from executing, silently skipping the AddGlobalPlayer registration
      entirely. There was no error visible client-side; only a stack
      trace in the server console.

      FIX: both qb-core and qb-target are now waited on in a retry loop
      before anything that depends on them runs, matching the pattern
      already used for qb-target readiness in the NPC subsystem.

    v1.2.0 (kept):
      - FreezeEntityPosition always released even if DoRobbery errors mid-flow
      - isRobbing always reset on any exit path
      - qs_handsup statebag cleared on local vehicle entry
      - Vehicle entry guard during the robbery animation itself
      - Vehicle entry guard skips entirely for restrained/cuffed players
---------------------------------------------------------------------------]]

--======================================================================
-- SHARED BOOTSTRAP (used by this file, client/npc.lua, client/dispatch.lua)
--======================================================================

QBCore   = nil
hasOxLib = false

CreateThread(function()
    local waited = 0
    while GetResourceState('qb-core') ~= 'started' and waited < 30000 do
        Wait(100)
        waited = waited + 100
    end

    local ok, obj = pcall(function() return exports['qb-core']:GetCoreObject() end)
    if ok then
        QBCore = obj
    else
        print('[cobra-robbery] ^1ERROR: failed to get qb-core core object — is qb-core actually started?^0')
    end

    if GetResourceState('ox_lib') == 'started' then
        local okLib, val = pcall(function() return lib end)
        hasOxLib = okLib and val ~= nil
    end
end)

function Notify(msg, ntype)
    ntype = ntype or 'error'

    if (Config.Notifications == 'ox' or Config.Notifications == 'auto') and hasOxLib then
        local ok = pcall(function()
            lib.notify({ title = 'Robbery', description = msg, type = ntype })
        end)
        if ok then return end
    end

    if QBCore and QBCore.Functions and QBCore.Functions.Notify then
        QBCore.Functions.Notify(msg, ntype, 5000)
        return
    end

    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, false)
end

-- Single source of truth weapon check, shared with the NPC subsystem.
function HasAllowedWeapon()
    local weapon = GetSelectedPedWeapon(PlayerPedId())
    if weapon == GetHashKey('weapon_unarmed') then return false end
    if not next(Config.AllowedWeapons) then return true end
    return Config.AllowedWeapons[weapon] == true
end

--======================================================================
-- RPEMOTES-REBORN HANDS-UP BRIDGE
--
-- exports['rpemotes-reborn']:IsPlayerInHandsUp() only checks the calling
-- client's OWN ped — there's no way for the robber's client to call it
-- against someone else. So every client polls its own state here and
-- mirrors any change into its own statebag, which other clients (the
-- robber) can then read normally via Player(id).state. This runs
-- regardless of which hands-up source a given player is using; if
-- rpemotes-reborn isn't running the pcall just fails harmlessly forever.
--======================================================================

CreateThread(function()
    local lastValue = false

    while true do
        Wait(500)

        if GetResourceState('rpemotes-reborn') == 'started' then
            local ok, result = pcall(function()
                return exports['rpemotes-reborn']:IsPlayerInHandsUp()
            end)
            local isUp = ok and result == true

            if isUp ~= lastValue then
                lastValue = isUp
                LocalPlayer.state:set(Config.PlayerRobbery.RPEmotesHandsUpState, isUp, true)
            end
        end
    end
end)

--======================================================================
-- PLAYER ROBBERY
--======================================================================

local cfg       = Config.PlayerRobbery
local cooldowns = {}   -- [robberServerId] = gameTimer (ms)

-- ─── Statebag reader (client-side, remote player) ───────────────────────────

local function ReadStatebag(targetSrc, key)
    if not key then return nil end
    local localId = GetPlayerFromServerId(targetSrc)
    if localId == -1 then return nil end
    return Player(localId).state[key]
end

-- ─── Robbable state check ───────────────────────────────────────────────────

local function IsRobbable(targetSrc)
    if ReadStatebag(targetSrc, cfg.PPoliceStates.cuffed)     then return true, 'cuffed'      end
    if ReadStatebag(targetSrc, cfg.PPoliceStates.ziptied)    then return true, 'ziptied'     end
    if ReadStatebag(targetSrc, cfg.QSHandsUpState)           then return true, 'handsup'     end
    if ReadStatebag(targetSrc, cfg.RPEmotesHandsUpState)     then return true, 'handsup'     end
    if ReadStatebag(targetSrc, cfg.OSPStates.unconscious)    then return true, 'unconscious' end
    if ReadStatebag(targetSrc, cfg.OSPStates.dead)           then return true, 'dead'        end
    return false, nil
end

-- ─── Local restraint check (for the vehicle entry guard) ────────────────────

local CUFF_STATE_KEYS = {
    'isCuffed', 'isHandcuffed', 'isZiptied', 'isRestrained',
    'cuffed', 'handcuffed', 'restrained',
}

local function IsLocalPlayerRestrained()
    local state = LocalPlayer.state
    for _, key in ipairs(CUFF_STATE_KEYS) do
        if state[key] then return true end
    end
    local ok, result = pcall(function() return exports['qb-policejob']:IsHandcuffed() end)
    if ok and result then return true end
    return false
end

-- ─── Cooldown gate ──────────────────────────────────────────────────────────

local function CheckCooldown()
    local src = GetPlayerServerId(PlayerId())
    local t   = cooldowns[src]
    if t and (GetGameTimer() - t) < cfg.RobCooldown then
        return false
    end
    cooldowns[src] = GetGameTimer()
    return true
end

-- ─── Ped cleanup helper ─────────────────────────────────────────────────────

local function CleanupRobberPed(ped, dict, clip)
    FreezeEntityPosition(ped, false)
    if dict and clip and HasAnimDictLoaded(dict) then
        StopAnimTask(ped, dict, clip, 1.0)
    end
    ClearPedTasks(ped)
    ResetPedMovementClipset(ped, 0)
    SetPedResetFlag(ped, 322, true)
end

-- ─── Core robbery sequence ──────────────────────────────────────────────────

local isRobbing = false

local function DoRobbery(targetSrc)
    if isRobbing then return end

    if not CheckCooldown() then
        Notify(_L('too_fast'), 'error')
        return
    end

    if not HasAllowedWeapon() then
        Notify(_L('need_weapon'), 'error')
        return
    end

    local robbable, _ = IsRobbable(targetSrc)
    if not robbable then
        Notify(_L('cannot_rob_now'), 'error')
        return
    end

    isRobbing = true

    local robberPed = PlayerPedId()
    local dict       = cfg.RobAnimation.dict
    local clip       = cfg.RobAnimation.clip
    local aborted    = false

    local ok, err = pcall(function()
        FreezeEntityPosition(robberPed, true)
        SetCurrentPedWeapon(robberPed, GetHashKey('weapon_unarmed'), true)

        RequestAnimDict(dict)
        local t = 0
        while not HasAnimDictLoaded(dict) and t < 100 do
            Wait(50); t = t + 1
        end

        if HasAnimDictLoaded(dict) then
            TaskPlayAnim(robberPed, dict, clip,
                8.0, -8.0, cfg.RobAnimation.duration,
                cfg.RobAnimation.flag, 0, false, false, false)

            local elapsed = 0
            local step    = 100
            while elapsed < cfg.RobAnimation.duration do
                Wait(step)
                elapsed = elapsed + step
                if IsPedInAnyVehicle(robberPed, false) then
                    aborted = true
                    break
                end
            end

            StopAnimTask(robberPed, dict, clip, 1.0)
        end
    end)

    CleanupRobberPed(robberPed, dict, clip)
    isRobbing = false

    if not ok then
        print('[cobra-robbery] DoRobbery pcall error: ' .. tostring(err))
        return
    end

    if aborted then
        Notify(_L('rob_cancelled_veh'), 'error')
        return
    end

    local stillRobbable, _ = IsRobbable(targetSrc)
    if not stillRobbable then
        Notify(_L('rob_cancelled_chg'), 'error')
        return
    end

    TriggerServerEvent('cobra-robbery:server:OpenInventory', targetSrc)
end

-- ─── Vehicle entry guard — clear local player's own handsup state ───────────

AddEventHandler('baseevents:enteredVehicle', function(_veh, _seat)
    if IsLocalPlayerRestrained() then
        return
    end

    local myState = LocalPlayer.state
    if myState[cfg.QSHandsUpState] then
        myState:set(cfg.QSHandsUpState, false, true)
    end
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, false)
    ClearPedTasks(ped)
    ResetPedMovementClipset(ped, 0)
    SetPedResetFlag(ped, 322, true)
end)

-- ─── qb-target registration — GLOBAL PLAYER, not per-entity ────────────────
-- Registering through AddGlobalPlayer uses the same table qb-target's
-- raycast loop prioritises for player peds, so the option reliably
-- appears. canInteract receives the entity handle directly (not a server
-- id), so the server id is resolved here.
--
-- Self-healing: same as the NPC subsystem in client/npc.lua. AddGlobalPlayer
-- lives in qb-target's own memory and resets if qb-target itself ever
-- restarts independently — re-registered on both our own startup AND any
-- later qb-target restart.

local function GetServerIdFromPed(entity)
    if not DoesEntityExist(entity) then return nil end
    if not IsPedAPlayer(entity) then return nil end
    local playerIndex = NetworkGetPlayerIndexFromPed(entity)
    if playerIndex == -1 then return nil end
    return GetPlayerServerId(playerIndex)
end

local function registerPlayerRobberyTarget()
    if not cfg.Enabled then
        if Config.Debug then
            print('[cobra-robbery] Player robbery disabled via Config.PlayerRobbery.Enabled — skipping target registration')
        end
        return
    end

    if GetResourceState('qb-target') ~= 'started' then
        if Config.Debug then
            print('[cobra-robbery] ^3registerPlayerRobberyTarget called but qb-target is not started — skipping^0')
        end
        return
    end

    exports['qb-target']:AddGlobalPlayer({
        options = {
            {
                icon  = 'fas fa-hand-holding-usd',
                label = 'Rob Player',
                action = function(entity)
                    local targetSrc = GetServerIdFromPed(entity)
                    if not targetSrc then return end
                    DoRobbery(targetSrc)
                end,
                canInteract = function(entity)
                    local targetSrc = GetServerIdFromPed(entity)
                    if not targetSrc then return false end
                    if not HasAllowedWeapon() then return false end
                    local ok, _ = IsRobbable(targetSrc)
                    return ok
                end,
            },
        },
        distance = cfg.TargetDistance,
    })

    if Config.Debug then
        print('[cobra-robbery] qb-target AddGlobalPlayer registered for player robbery')
    end
end

CreateThread(function()
    local waited = 0
    while GetResourceState('qb-target') ~= 'started' and waited < 30000 do
        Wait(100)
        waited = waited + 100
    end

    if GetResourceState('qb-target') ~= 'started' then
        print('[cobra-robbery] ^1ERROR: qb-target never started — player robbery target option will not register^0')
        return
    end

    registerPlayerRobberyTarget()
end)

AddEventHandler('onResourceStart', function(resName)
    if resName ~= 'qb-target' then return end

    SetTimeout(500, function()
        if Config.Debug then
            print('[cobra-robbery] Detected qb-target restart — re-registering player robbery target option')
        end
        registerPlayerRobberyTarget()
    end)
end)

-- Heartbeat: see matching comment in client/npc.lua for rationale.
CreateThread(function()
    while true do
        Wait(3 * 60 * 1000) -- 3 minutes
        if cfg.Enabled and GetResourceState('qb-target') == 'started' then
            registerPlayerRobberyTarget()
        end
    end
end)

-- ─── Debug command (unrestricted — works from F8 console too) ──────────────

RegisterCommand('rob_debugstate', function()
    local myPed    = PlayerPedId()
    local myCoords = GetEntityCoords(myPed)
    local closest, closestDist = -1, 9999.0

    for _, localId in ipairs(GetActivePlayers()) do
        if localId ~= PlayerId() then
            local ped  = GetPlayerPed(localId)
            local dist = #(myCoords - GetEntityCoords(ped))
            if dist < closestDist then
                closestDist = dist
                closest     = localId
            end
        end
    end

    if closest == -1 then
        print('[cobra-robbery] No nearby players found.')
        return
    end

    local src = GetPlayerServerId(closest)
    print(('[cobra-robbery] Statebags for server id %d (%.1f m away):'):format(src, closestDist))

    local probe = {
        'isHandcuffed', 'isCuffed', 'isZiptied', 'isRestrained',
        'isTied', 'isRoped', 'handcuffed', 'ziptied', 'restrained',
        'qs_handsup', 'rpemotes_handsup',
        'isUnconscious', 'isDead', 'inLastStand', 'isDown',
        'hasTrackingband',
    }

    for _, key in ipairs(probe) do
        local val = ReadStatebag(src, key)
        if val ~= nil then
            print(('  [FOUND] %-22s = %s'):format(key, tostring(val)))
        end
    end
    print('[cobra-robbery] (only keys with a value are shown above)')
end, false)

RegisterCommand('rob_debugtarget', function()
    print(('[cobra-robbery] qb-target state: %s'):format(GetResourceState('qb-target')))
    print(('[cobra-robbery] qb-core state: %s'):format(GetResourceState('qb-core')))
    print(('[cobra-robbery] QBCore object resolved: %s'):format(tostring(QBCore ~= nil)))
    print(('[cobra-robbery] Equipped weapon hash: %s'):format(tostring(GetSelectedPedWeapon(PlayerPedId()))))
    print(('[cobra-robbery] HasAllowedWeapon(): %s'):format(tostring(HasAllowedWeapon())))
end, false)

RegisterNetEvent('cobra-robbery:client:RobberyComplete', function()
    -- Add sounds, UI flashes, etc. here if desired.
end)
