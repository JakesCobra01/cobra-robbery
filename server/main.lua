--[[---------------------------------------------------------------------------
    cobra-robbery | server/main.lua  v2.0.0
    Cobra Development

    Player robbery server validation. Also hosts the shared QBCore object
    and Notify helper used by server/npc.lua and server/webhook.lua.

    Server mirrors every client check independently:
      proximity · rate limit · restraint statebags · player validity
    This ensures no spoofed TriggerServerEvent can bypass the gates.
---------------------------------------------------------------------------]]

-- Safe even though fxmanifest.lua's `dependencies` block guarantees qb-core
-- starts first — belt and suspenders against any manual load-order overrides.
local qbOk, qbObj = pcall(function() return exports['qb-core']:GetCoreObject() end)
QBCore = qbOk and qbObj or nil
if not QBCore then
    print('[cobra-robbery] ^1ERROR: failed to get qb-core core object server-side^0')
end

function Notify(src, msg, ntype)
    ntype = ntype or 'error'
    if Config.Notifications == 'ox' then
        TriggerClientEvent('ox_lib:notify', src, {
            title = 'Robbery', description = msg, type = ntype
        })
    else
        TriggerClientEvent('QBCore:Notify', src, msg, ntype)
    end
end

--======================================================================
-- PLAYER ROBBERY
--======================================================================

local cfg = Config.PlayerRobbery

-- ─── Server-side statebag reader ────────────────────────────────────────────

local function SB(targetSrc, key)
    if not key then return nil end
    return Player(targetSrc).state[key]
end

-- ─── Server-side validation ─────────────────────────────────────────────────

local function Validate(robberSrc, targetSrc)
    if not robberSrc or not targetSrc then return false, 'invalid_player' end
    if robberSrc == targetSrc           then return false, 'self'          end

    local robber = QBCore.Functions.GetPlayer(robberSrc)
    local target = QBCore.Functions.GetPlayer(targetSrc)
    if not robber or not target then return false, 'invalid_player' end

    local rPed = GetPlayerPed(robberSrc)
    local tPed = GetPlayerPed(targetSrc)
    if not DoesEntityExist(rPed) or not DoesEntityExist(tPed) then
        return false, 'ped_missing'
    end

    local dist = #(GetEntityCoords(rPed) - GetEntityCoords(tPed))
    if dist > (cfg.TargetDistance + 3.0) then
        return false, 'too_far'
    end

    if SB(targetSrc, cfg.PPoliceStates.cuffed)   then return true, 'cuffed'      end
    if SB(targetSrc, cfg.PPoliceStates.ziptied)  then return true, 'ziptied'     end
    if SB(targetSrc, cfg.QSHandsUpState)         then return true, 'handsup'     end
    if SB(targetSrc, cfg.RPEmotesHandsUpState)   then return true, 'handsup'     end
    if SB(targetSrc, cfg.OSPStates.unconscious)  then return true, 'unconscious' end
    if SB(targetSrc, cfg.OSPStates.dead)         then return true, 'dead'        end

    return false, 'state_expired'
end

-- ─── Rate limiting ──────────────────────────────────────────────────────────

local lastRob = {}

local function RateLimited(src)
    local now = os.time()
    local sec = math.ceil(cfg.RobCooldown / 1000)
    if lastRob[src] and (now - lastRob[src]) < sec then
        return true
    end
    lastRob[src] = now
    return false
end

-- ─── Main event ─────────────────────────────────────────────────────────────

RegisterNetEvent('cobra-robbery:server:OpenInventory', function(targetSrc)
    local robberSrc = source

    if not cfg.Enabled then
        if Config.Debug then
            print(('[cobra-robbery] Rejected OpenInventory from src=%d — player robbery disabled'):format(robberSrc))
        end
        return
    end

    if RateLimited(robberSrc) then
        Notify(robberSrc, _L('too_fast'), 'error')
        return
    end

    local ok, reason = Validate(robberSrc, targetSrc)

    if not ok then
        local msgs = {
            invalid_player = 'Invalid player.',
            self           = 'You cannot rob yourself.',
            too_far        = 'You moved too far away.',
            ped_missing    = 'Target not found.',
            state_expired  = 'The situation changed — robbery cancelled.',
        }
        Notify(robberSrc, msgs[reason] or 'Cannot rob that player.', 'error')
        print(('[cobra-robbery] BLOCKED src=%d -> target=%d | reason=%s'):format(
            robberSrc, targetSrc, reason or 'unknown'))
        return
    end

    local success, err = pcall(function()
        exports['qs-inventory']:SearchPlayer(robberSrc, targetSrc)
    end)

    if not success then
        print('[cobra-robbery] SearchPlayer export failed, trying fallback. Error: ' .. tostring(err))
        TriggerClientEvent('qs-inventory:client:openInventory', robberSrc, {
            type = 'player',
            id   = targetSrc,
        })
    end

    Notify(robberSrc, _L('searched_player'), 'success')
    Notify(targetSrc, _L('being_robbed'),    'error')

    TriggerClientEvent('cobra-robbery:client:RobberyComplete', robberSrc)

    local rData = QBCore.Functions.GetPlayer(robberSrc)
    local tData = QBCore.Functions.GetPlayer(targetSrc)
    local rName = rData and (rData.PlayerData.charinfo.firstname .. ' ' .. rData.PlayerData.charinfo.lastname) or tostring(robberSrc)
    local tName = tData and (tData.PlayerData.charinfo.firstname .. ' ' .. tData.PlayerData.charinfo.lastname) or tostring(targetSrc)

    print(('[cobra-robbery] %s (src=%d) robbed %s (src=%d) | state: %s'):format(
        rName, robberSrc, tName, targetSrc, reason))

    if type(CobraLogInteraction) == 'function' then
        CobraLogInteraction(robberSrc, 'player_robbery', { targetName = tName, state = reason })
    end
end)

-- ─── Cleanup ────────────────────────────────────────────────────────────────

AddEventHandler('playerDropped', function()
    lastRob[source] = nil
end)
