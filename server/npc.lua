--======================================================================
-- cobra-robbery / server/npc.lua
-- NPC loot giving + police count callback. Uses the shared QBCore object
-- from server/main.lua.
--======================================================================

local cfg = Config.NPCRobbery

local function includes(tbl, val)
    for _, v in ipairs(tbl or {}) do if v == val then return true end end
    return false
end

--======================================================================
-- POLICE COUNT
--======================================================================

local function getPoliceCount()
    local count = 0
    local players = QBCore.Functions.GetQBPlayers and QBCore.Functions.GetQBPlayers() or {}
    for _, xPlayer in pairs(players) do
        local pd = xPlayer.PlayerData or xPlayer
        local job = pd.job or {}
        if includes(cfg.PoliceJobs, job.name) and (job.onduty == nil or job.onduty == true) then
            count = count + 1
        end
    end
    return count
end

if cfg.Enabled then
    if QBCore.Functions and QBCore.Functions.CreateCallback then
        QBCore.Functions.CreateCallback('cobra_hostage:server:getPoliceCount', function(source, cb)
            cb(getPoliceCount())
        end)
    end

    if GetResourceState('ox_lib') == 'started' then
        pcall(function()
            lib.callback.register('cobra_hostage:server:getPoliceCount', function(source)
                return getPoliceCount()
            end)
        end)
    end
end

--======================================================================
-- QS-INVENTORY ITEM/MONEY HELPERS
--======================================================================

local function addItem(src, item, amount, metadata)
    if not src or not item or not amount or amount <= 0 then return false end

    local ok = pcall(function()
        exports['qs-inventory']:AddItem(src, item, amount, nil, metadata)
    end)

    if not ok and Config.Debug then
        print(('[cobra-robbery] qs-inventory AddItem failed for item "%s"'):format(item))
    end

    return ok
end

-- Pays out money loot according to Config.NPCRobbery.MoneyType.
-- 'black_money': plain qs-inventory item, quantity = dollar amount, no
-- metadata — matches a no-meta black_money item where 1 unit = $1.
-- 'cash': clean QBCore money via CashAccount.
local function giveMoney(src, amount)
    if not amount or amount <= 0 then return false end

    if cfg.MoneyType == 'cash' then
        local xPlayer = QBCore.Functions.GetPlayer(src)
        if not xPlayer then return false end
        return xPlayer.Functions.AddMoney(cfg.CashAccount, amount, 'cobra-robbery')
    end

    return addItem(src, cfg.BlackMoneyItem, amount, nil)
end

--======================================================================
-- GIVE LOOT
--======================================================================
-- SECURITY FIX: this handler used to trust the client's `loot` table
-- completely for items (no whitelist, no per-item cap) and had no rate
-- limit at all — a bare TriggerServerEvent call, with no NPC interaction
-- ever happening, could hand out any item name/amount/metadata instantly
-- and repeatedly. Money was at least clamped to Loot.money.max, but items
-- were not, and nothing stopped spamming the event itself.
--
-- The NPC ped is an ambient, client-only entity with no server-side handle,
-- so the server can't prove a specific interaction took place — but it CAN
-- cap the damage to exactly what Config.NPCRobbery.Loot allows, no faster
-- than once per Config.NPCRobbery.GlobalCooldownMs per player.

local lastLoot = {}

-- Returns whether `name` is a configured droppable item, and the amount
-- clamped into that item's own configured min/max — never the client's
-- raw amount.
local function isAllowedItem(name, amount)
    for _, cfgItem in ipairs(cfg.Loot.items or {}) do
        if cfgItem.name == name then
            local max = cfgItem.max or cfgItem.min or amount
            local min = cfgItem.min or 1
            return true, math.max(min, math.min(amount, max))
        end
    end
    return false, nil
end

RegisterNetEvent('cobra_hostage:server:giveLoot', function(loot)
    local src = source
    if not cfg.Enabled then
        if Config.Debug then
            print(('[cobra-robbery] Rejected giveLoot from src=%d — NPC robbery disabled'):format(src))
        end
        return
    end
    if not loot or type(loot) ~= 'table' then return end

    local now       = GetGameTimer()
    local cooldown  = cfg.GlobalCooldownMs or 20000
    if lastLoot[src] and (now - lastLoot[src]) < cooldown then
        if Config.Debug then
            print(('[cobra-robbery] Rejected giveLoot from src=%d — on cooldown'):format(src))
        end
        return
    end
    lastLoot[src] = now

    -- Re-validate against config bounds server-side; never trust client amounts blindly.
    local money = tonumber(loot.money) or 0
    if money > 0 then
        local lootCfg = cfg.Loot.money
        money = math.max(0, math.min(money, lootCfg.max))
        giveMoney(src, money)
    end

    if type(loot.items) == 'table' then
        for _, it in ipairs(loot.items) do
            if it.name and (it.amount or 1) > 0 then
                local allowed, clampedAmount = isAllowedItem(it.name, it.amount or 1)
                if allowed then
                    -- metadata is intentionally dropped: legitimate loot (rollLoot in
                    -- client/npc.lua) never sets it, so there's no valid source for it.
                    addItem(src, it.name, clampedAmount, nil)
                elseif Config.Debug then
                    print(('[cobra-robbery] Rejected non-whitelisted loot item "%s" from src=%d'):format(tostring(it.name), src))
                end
            end
        end
    end

    if type(CobraLogInteraction) == 'function' then
        CobraLogInteraction(src, 'loot_pickup', { money = money, moneyType = cfg.MoneyType, items = loot.items })
    end
end)

AddEventHandler('playerDropped', function()
    lastLoot[source] = nil
end)
