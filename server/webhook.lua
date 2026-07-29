--======================================================================
-- cobra-robbery / server/webhook.lua
-- Shared Discord logging for both player robbery and NPC interactions.
--======================================================================

local function hasWebhook()
    return Config and Config.Webhook and Config.Webhook.url and Config.Webhook.url ~= ''
end

local function sendWebhook(title, description, color)
    if not hasWebhook() then return end

    local cfg = Config.Webhook
    local fullTitle = title
    if cfg.serverTag and cfg.serverTag ~= '' then
        fullTitle = ('[%s] %s'):format(cfg.serverTag, title)
    end

    local embed = {
        title       = fullTitle,
        description = description,
        color       = color or 5814783,
        footer      = { text = 'cobra-robbery' },
        timestamp   = os.date('!%Y-%m-%dT%H:%M:%SZ'),
    }

    local payload = json.encode({
        username   = cfg.username or 'cobra-robbery',
        avatar_url = (cfg.avatar and cfg.avatar ~= '') and cfg.avatar or nil,
        embeds     = { embed },
    })

    PerformHttpRequest(cfg.url, function(err, text, headers)
        if err ~= 200 and err ~= 204 and Config.Debug then
            print(('[cobra-robbery][webhook] Discord error %s: %s'):format(tostring(err), tostring(text)))
        end
    end, 'POST', payload, { ['Content-Type'] = 'application/json' })
end

local InteractionMeta = {
    loot_pickup     = { emoji = ':package:', label = 'NPC Robbed', color = 5025616 },
    player_robbery  = { emoji = ':moneybag:', label = 'Player Robbed', color = 15105570 },
}

local function summarize(action, extra)
    local parts = {}

    if action == 'player_robbery' then
        if extra.targetName then
            table.insert(parts, ('**Target:** %s'):format(extra.targetName))
        end
        if extra.state then
            table.insert(parts, ('**State:** %s'):format(extra.state))
        end
    else
        if extra.money and extra.money > 0 then
            local label = (extra.moneyType == 'cash') and 'Cash' or 'Black Money'
            table.insert(parts, ('**%s:** $%d'):format(label, extra.money))
        end
        if extra.items and #extra.items > 0 then
            local itemParts = {}
            for _, it in ipairs(extra.items) do
                table.insert(itemParts, ('%s x%d'):format(it.name or '?', it.amount or 1))
            end
            table.insert(parts, '**Items:** ' .. table.concat(itemParts, ', '))
        end
    end

    if #parts == 0 then return 'Nothing of value' end
    return table.concat(parts, '\n')
end

function CobraLogInteraction(src, action, extra)
    if not hasWebhook() then return end
    if not src then return end

    local meta = InteractionMeta[action] or { emoji = ':question:', label = action or 'Unknown', color = 5814783 }
    local name = GetPlayerName(src) or ('ID ' .. tostring(src))
    local ped = GetPlayerPed(src)
    local coords = (ped and ped ~= 0) and GetEntityCoords(ped) or nil

    local lines = {}
    table.insert(lines, meta.emoji .. ' **' .. meta.label .. '**')
    table.insert(lines, '')
    table.insert(lines, (':bust_in_silhouette: **Player:** %s (ID %d)'):format(name, src))
    if coords then
        table.insert(lines, (':round_pushpin: **Location:** `%.1f, %.1f, %.1f`'):format(coords.x, coords.y, coords.z))
    end

    if extra and type(extra) == 'table' then
        table.insert(lines, '')
        table.insert(lines, summarize(action, extra))
    end

    sendWebhook('Robbery Log', table.concat(lines, '\n'), meta.color)
end
