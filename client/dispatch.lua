--======================================================================
-- cobra-robbery / client/dispatch.lua
-- ps-dispatch only, per server stack. Used by the NPC subsystem.
--======================================================================

local function getStreetLabelAt(coords)
    local s1, s2 = GetStreetNameAtCoord(coords.x, coords.y, coords.z)
    local street1 = s1 and GetStreetNameFromHashKey(s1) or ''
    local street2 = s2 and GetStreetNameFromHashKey(s2) or ''
    if street1 == '' then return street2 end
    if street2 == '' then return street1 end
    return street1 .. ' / ' .. street2
end

-- kind: 'Robbery' | 'Hostage' | 'Execution' (matches Config.Dispatch keys)
function CobraDispatchAlert(kind, coords)
    if not Config.Dispatch.Enabled then return end

    local cfg = Config.Dispatch[kind]
    if not cfg then return end

    if not Bridge_IsStarted('ps-dispatch') then
        if Config.Debug then print('[cobra-robbery] ps-dispatch not started, skipping alert') end
        return
    end

    local ok = pcall(function()
        exports['ps-dispatch']:CustomAlert({
            coords       = coords,
            message      = cfg.title .. ' - ' .. cfg.message,
            dispatchCode = cfg.dispatchCode,
            description  = cfg.message,
            radius       = 0,
            sprite       = cfg.sprite,
            color        = cfg.colour,
            scale        = cfg.scale,
            length       = cfg.length,
            jobs         = cfg.jobs,
        })
    end)

    if not ok and Config.Debug then
        print('[cobra-robbery] ps-dispatch:CustomAlert failed')
    end
end

function Bridge_IsStarted(resource)
    local s = GetResourceState(resource)
    return s == 'started' or s == 'starting'
end

RegisterCommand('cobratesthostage', function()
    local p = GetEntityCoords(PlayerPedId())
    CobraDispatchAlert('Robbery', p)
    Notify('Test dispatch sent', 'info')
end, false)
