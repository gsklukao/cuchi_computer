local PlayersInChat = {}

-- [SEC] tipo e tamanho no servidor + limite de mensagens (era possível inundar o chat de todos)
local ultimaMsg = {}
AddEventHandler("playerDropped", function() ultimaMsg[source] = nil end)

Framework.RegisterServerCallback("ccmp:cin:connect", function(id, cb, username)
    if type(username) ~= "string" or IsStringBlank(username) or #username > 24 then return cb(false) end
    local sanitizedUsername = Sanitize(username)

    if not IsUsernameFree(sanitizedUsername) then
        return cb(false)
    end

    PlayersInChat[id] = sanitizedUsername
    cb(sanitizedUsername)
end)

RegisterNetEvent("ccmp:cin:disconnect", function()
    local username = PlayersInChat[source]
    if username then
        PlayersInChat[source] = nil
        SendToChat(username)
    end
end)

RegisterNetEvent("ccmp:cin:message", function(message)
    local src = source
    if type(message) ~= "string" or #message > 300 then return end
    local agora = GetGameTimer()
    if ultimaMsg[src] and agora - ultimaMsg[src] < 1000 then return end
    ultimaMsg[src] = agora
    local sanitizedMessage = Sanitize(message)

    if IsStringBlank(sanitizedMessage) then
        return
    end

    local username = PlayersInChat[source]
    if username then
        SendToChat(username, sanitizedMessage)
    end
end)

function IsUsernameFree(usernameWanted)
    for _, username in pairs(PlayersInChat) do
        if username == usernameWanted then
            return false
        end
    end
    return true
end

function SendToChat(username, message)
    for id, _ in pairs(PlayersInChat) do
        TriggerClientEvent("ccmp:cin:chat", id, username, message)
    end
end

AddEventHandler("playerDropped", function()
    local username = PlayersInChat[source]
    if username then
        PlayersInChat[source] = nil
        SendToChat(username)
    end
end)
