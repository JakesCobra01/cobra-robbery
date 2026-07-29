Lang = Lang or {}

local Strings = {
    -- NPC robbery / hostage
    ['opt_kneel']         = 'Order to Kneel',
    ['opt_money']         = 'Demand Money',
    ['opt_follow']        = 'Force to Follow',
    ['opt_hostage']       = 'Take Hostage',
    ['opt_leave']         = 'Leave',

    ['title_threaten']    = 'THREATEN',

    ['hint_default']      = '[ E to confirm  -  BACKSPACE to cancel ]',

    ['npc_resisted']      = 'They resisted!',
    ['npc_kneeling']      = 'They are kneeling.',
    ['npc_following']     = 'They are now following you.',
    ['hostage_taken']     = 'You have taken a hostage.',
    ['hostage_released']  = 'Hostage released.',
    ['hostage_executed']  = 'You executed the hostage.',
    ['max_controlled']    = 'You are already controlling too many people.',
    ['on_cooldown']       = 'You need to wait before trying that again.',
    ['too_far']           = 'You moved too far away.',
    ['npc_fled']          = 'They ran off.',
    ['not_enough_police'] = 'There are not enough police online right now.',
    ['loot_dropped']      = 'They dropped something on the ground.',
    ['loot_pickup_hint']  = 'Pick up the loot',

    -- Player robbery
    ['need_weapon']       = 'You need a weapon in your hand.',
    ['too_fast']           = 'You are moving too fast. Slow down.',
    ['cannot_rob_now']    = 'That person cannot be robbed right now.',
    ['rob_cancelled_veh'] = 'Robbery cancelled — you entered a vehicle.',
    ['rob_cancelled_chg'] = 'The situation changed — robbery cancelled.',
    ['searched_player']  = 'You searched the player.',
    ['being_robbed']      = 'You are being robbed!',
}

function _L(key, ...)
    local str = Strings[key] or key
    if select('#', ...) > 0 then
        return str:format(...)
    end
    return str
end
