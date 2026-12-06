Framework = nil

local success, result
if Config.Framework == "esx" then
    success, result = pcall(function()
        if Config.FrameworkOptionalExportName ~= "" then
            return exports[Config.FrameworkResourceName][Config.FrameworkOptionalExportName]()
        end
        return exports[Config.FrameworkResourceName]:getSharedObject()
    end)
elseif Config.Framework == "qbcore" then
    success, result = pcall(function()
        if Config.FrameworkOptionalExportName ~= "" then
            return exports[Config.FrameworkResourceName][Config.FrameworkOptionalExportName]()
        end
        return exports[Config.FrameworkResourceName]:GetCoreObject()
    end)
end

if success then
    Framework = result

    if Config.Framework == "qbcore" then -- standardization of framework functions
        Framework.RegisterServerCallback = Framework.Functions.CreateCallback
        Framework.GetPlayerFromId = Framework.Functions.GetPlayer
        Framework.RegisterUsableItem = Framework.Functions.CreateUseableItem
        Framework.GetPlayers = Framework.Functions.GetPlayers
    end
else
    print("^1Error loading the framework.\n-> Check if you entered the good framework value and its resource name in ^7"..GetCurrentResourceName().."/config.lua\nNote that this resource ^1must^7 be started after your framework resource.")
end

math.randomseed(os.time())

if Config.UseItem and Config.UseItem ~= "" then
    Framework.RegisterUsableItem(Config.UseItem, function(src, item)
        if Config.Framework == "qbcore" then
            local Player = Framework.GetPlayerFromId(src)
            if Player.Functions.GetItemByName(item.name) ~= nil then
                TriggerClientEvent("cuchi_computer:useItem", src)
            end
        else
            TriggerClientEvent("cuchi_computer:useItem", src)
        end
    end)
end

-- Computer sessions are tracked by player on the server: the client only says where it opened,
-- and only its own session can be closed (it used to close any IP by sending its location).
local MAX_OPEN_DISTANCE = 5.0 -- meters between the player and the computer location
local openComputers = {} -- [source] = { ip = string, laptop = boolean }

function IsComputerOpenBy(src)
    return openComputers[src] ~= nil
end

local function CloseComputer(src)
    local session = openComputers[src]
    if not session then return end
    openComputers[src] = nil

    if session.laptop then
        RemoveIP(session.ip)
    else
        SetIPState(session.ip, false)
    end

    TriggerEvent("cuchi_computer:computerClosed", src)
end

Framework.RegisterServerCallback("ccmp:startComputer", function(id, cb, location, laptop)
    CloseComputer(id) -- a session left open (crash, NUI reload) is replaced, not kept forever

    if type(location) ~= "vector3" then return cb(false) end
    local ped = GetPlayerPed(id)
    if ped == 0 or #(GetEntityCoords(ped) - location) > MAX_OPEN_DISTANCE then return cb(false) end

    local ip = RegisterNewIP(location)
    if ip then
        openComputers[id] = { ip = ip, laptop = laptop == true }
    end
    cb(ip)
end)

RegisterNetEvent("ccmp:stopComputer", function()
    CloseComputer(source)
end)

AddEventHandler("playerDropped", function()
    CloseComputer(source)
end)

RegisterNetEvent("cuchi_computer:getIdentifier", function()
    local _source = source
    local identifier = Config.Functions.GetIdentifier(_source, Framework.GetPlayerFromId(_source))
    TriggerClientEvent("cuchi_computer:getIdentifier", _source, identifier)
end)

Framework.RegisterServerCallback("ccmp:ipTracer", function(_, cb, ip)
    cb(GetLocationFromIP(ip) or "DISCONNECTED")
end)

Framework.RegisterServerCallback("ccmp:netscan", function(_, cb)
    cb(GetAllIPAddresses())
end)

if Config.DataHeists.Enabled then
    -- Every step of the data heist is checked here. It used to be checked only by the client,
    -- so a modified client could call the breach and the claim directly and get the reward.
    local heistDelays = Config.DataHeists.TypeOfDelay == "each" and {} or 0
    local breachPaths = {} -- [netPath] = { coords = vector3, src = number }
    local heistState = {} -- [source] = { coords, ip, port, step, startedAt }
    local STEPS = { detect = 1, scan = 2, infiltrate = 3, breach = 4 }

    local function GetHeistAreaOf(src)
        local ped = GetPlayerPed(src)
        if ped == 0 then return nil end
        local coords = GetEntityCoords(ped)
        local nearest, nearestDistance
        for heistCoords, radius in pairs(Config.DataHeists.Areas) do
            local distance = #(coords - heistCoords)
            if distance <= radius and (not nearest or distance < nearestDistance) then
                nearest, nearestDistance = heistCoords, distance
            end
        end
        return nearest, coords
    end

    local function HeistIPFromCoords(c) -- unique ip address from the area coords
        local parts = {}
        for i, v in ipairs({ c.x, c.y, c.z, c.y - c.x }) do
            parts[i] = tostring(10 + (math.floor(v) % 200))
        end
        return table.concat(parts, ".")
    end

    local function HeistPortFromCoords(c)
        return tostring(1000 + (math.floor(c.x + c.y) % 64535))
    end

    local function IsShortString(v)
        return type(v) == "string" and #v <= 32
    end

    local function CallJobs(coords)
        local gps = vector2(coords.x, coords.y)
        local players = Framework.GetPlayers()

        for i = 1, #players, 1 do
            local player = Framework.GetPlayerFromId(players[i])

            if player then
                local jobName = ""
                if Config.Framework == "esx" then
                    jobName = player.job.name
                elseif Config.Framework == "qbcore" then
                    jobName = player.PlayerData.job.name
                end

                for j = 1, #Config.DataHeists.JobsToCall, 1 do
                    if jobName == Config.DataHeists.JobsToCall[j] then
                        TriggerClientEvent("ccmp:dataHeistCall", players[i], gps)
                        break
                    end
                end
            end
        end
    end

    local function ClearHeist(src)
        heistState[src] = nil
        for path, data in pairs(breachPaths) do
            if data.src == src then breachPaths[path] = nil end
        end
    end

    AddEventHandler("cuchi_computer:computerClosed", ClearHeist)
    AddEventHandler("playerDropped", function() ClearHeist(source) end)

    -- step: "detect" | "scan" | "infiltrate" | "breach"
    Framework.RegisterServerCallback("ccmp:dataHeistStep", function(id, cb, step, ip, port)
        if not STEPS[step] or not IsComputerOpenBy(id) then return cb(false) end

        local area, coords = GetHeistAreaOf(id)
        if not area then
            heistState[id] = nil
            return cb(false)
        end

        if step == "detect" then
            ClearHeist(id)
            heistState[id] = {
                coords = area,
                ip = HeistIPFromCoords(area),
                port = HeistPortFromCoords(area),
                step = STEPS.detect,
                startedAt = os.time()
            }
            return cb(heistState[id].ip)
        end

        local state = heistState[id]
        if not state or state.coords ~= area then return cb(false) end

        if step == "scan" then
            if ip ~= state.ip then return cb(false) end
            state.step = math.max(state.step, STEPS.scan)
            return cb(state.port)
        end

        if not IsShortString(ip) or not IsShortString(port) or ip ~= state.ip or port ~= state.port then
            return cb(false)
        end
        if state.step < STEPS.scan then return cb(false) end

        if step == "infiltrate" then
            state.step = math.max(state.step, STEPS.infiltrate)
            return cb(true)
        end

        -- breach
        if state.step < STEPS.infiltrate then return cb("no") end

        local delay = (Config.DataHeists.TypeOfDelay == "each" and (heistDelays[area] or 0) or heistDelays)
        if os.time() - delay < Config.DataHeists.Delay * 60 then -- os.time() is in seconds
            return cb("delay")
        end

        if Config.DataHeists.TypeOfDelay == "each" then
            heistDelays[area] = os.time()
        else
            heistDelays = os.time()
        end

        CallJobs(coords)

        local netPath = "//breach-temp" .. math.random(0, 100000) .. "/breached/data/dump-" .. math.random(0, 100000)
        breachPaths[netPath] = { coords = area, src = id }
        state.step = STEPS.breach
        cb(netPath)
    end)

    Framework.RegisterServerCallback("ccmp:dataHeistClaim", function(id, cb, netPath)
        local breach = type(netPath) == "string" and breachPaths[netPath]
        local state = heistState[id]
        if not breach or breach.src ~= id or not state or not IsComputerOpenBy(id) then return cb(false) end

        local area = GetHeistAreaOf(id)
        if area ~= breach.coords then return cb(false) end

        -- anti-automation: a scripted run cannot be faster than a player typing the commands
        if os.time() - state.startedAt < (Config.DataHeists.MinimumDuration or 0) then return cb(false) end

        ClearHeist(id)
        local player = Framework.GetPlayerFromId(id)
        if not player then return cb(false) end
        local reward = math.random(Config.DataHeists.Reward[1], Config.DataHeists.Reward[2])

        if Config.Framework == "esx" then
            player.addMoney(reward)
        elseif Config.Framework == "qbcore" then
            player.Functions.AddMoney("cash", reward)
        end

        cb(true, reward)
    end)
end
