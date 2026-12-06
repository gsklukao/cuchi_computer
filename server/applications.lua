local appCache = {
    ["market"] = {
        needsRefresh = true,
        result = nil
    }
}
local appQueries = {
    -- ["app name"] = "selection(s)"
    ["market"] = "id, seller, title, description"
}

-- ===========================================================================================
-- [SEC] Segurança no servidor (server-side hardening)
--  * Senhas do e-mail com hash bcrypt (GetPasswordHash/VerifyPasswordHash), nunca em texto puro.
--    Na 1ª subida: a coluna `password` passa de 32 para 255 e as senhas antigas viram hash.
--  * Limite de tentativas de login/criação/envio por jogador (força bruta e spam).
--  * Validação NO SERVIDOR de tipo, tamanho e HTML (o Sanitize roda só no cliente; um cheat
--    mandava <script> num anúncio/e-mail e ele rodava na tela de quem abrisse).
--  * Enviar e-mail exige estar logado (antes saía com remetente vazio).
-- ===========================================================================================
local SEC = { pronto = false }
local tentativas = {}

-- true se pode seguir; no máximo `max` chamadas por `janela` segundos, por jogador e por chave
local function dentroDoLimite(src, chave, max, janela)
    local agora = os.time()
    local k = tostring(src) .. ':' .. chave
    local t = tentativas[k]
    if not t or agora - t.inicio >= janela then t = { inicio = agora, n = 0 }; tentativas[k] = t end
    t.n = t.n + 1
    return t.n <= max
end
AddEventHandler('playerDropped', function()
    local p = tostring(source) .. ':'
    for k in pairs(tentativas) do if k:sub(1, #p) == p then tentativas[k] = nil end end
end)

local function tamanho(s) return utf8.len(s) or #s end

-- Texto vindo do cliente: string, não vazia (se obrigatória), dentro do tamanho da coluna e sem HTML.
-- O cliente legítimo já troca < > por &lt; &gt; e quebra de linha por <br/>; qualquer outra tag é recusada.
local function textoValido(s, max, obrigatorio)
    if s == nil then return not obrigatorio end
    if type(s) ~= 'string' then return false end
    if obrigatorio and IsStringBlank(s) then return false end
    if tamanho(s) > max then return false end
    if s:gsub('<br/>', ''):find('[<>]') then return false end
    return true
end

-- Nome para CRIAR conta: só letras, números, ponto, _ e -
local function usuarioValido(u)
    return type(u) == 'string' and #u >= 1 and #u <= 16 and u:match('^[%w%._%-]+$') ~= nil
end
-- Nome de conta que JÁ pode existir (login/destinatário): contas antigas podem ter outros caracteres
local function usuarioExistente(u)
    return textoValido(u, 16, true)
end

local function senhaValida(p)
    return type(p) == 'string' and #p >= 1 and #p <= 32
end

local function ehHash(v) return type(v) == 'string' and v:sub(1, 2) == '$2' end

-- Migração: coluna maior + senhas antigas viram hash (idempotente)
CreateThread(function()
    local okA, err = pcall(function()
        local tam = MySQL.scalar.await([[SELECT CHARACTER_MAXIMUM_LENGTH FROM information_schema.COLUMNS
            WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'computers_mail_accounts' AND COLUMN_NAME = 'password']])
        if tam == nil then return end -- tabela ainda não existe (recurso nunca usado)
        if tonumber(tam) < 100 then
            MySQL.query.await('ALTER TABLE `computers_mail_accounts` MODIFY `password` VARCHAR(255) COLLATE utf8mb4_bin NOT NULL')
            print('^2[cuchi_computer] coluna password ampliada para 255^7')
        end
        local antigas = MySQL.query.await("SELECT id, password FROM computers_mail_accounts WHERE password NOT LIKE '$2%'") or {}
        for _, r in ipairs(antigas) do
            MySQL.update.await('UPDATE computers_mail_accounts SET password = ? WHERE id = ?', { GetPasswordHash(r.password), r.id })
        end
        if #antigas > 0 then print(('^2[cuchi_computer] %d senha(s) antiga(s) convertida(s) para hash^7'):format(#antigas)) end
    end)
    if not okA then
        print('^1[cuchi_computer] migração das senhas falhou: ' .. tostring(err) .. ' (e-mail fica desativado até corrigir)^7')
        return
    end
    SEC.pronto = true
end)

CreateThread(function()
    MySQL.query("DELETE FROM computers_market WHERE (UNIX_TIMESTAMP() - timestamp) > ?", {AppConfig.Market.timeBeforeAutomaticDeletion}, function(result)
        if result.affectedRows > 0 then
            print("^4[INFO > MARKET]^7 Deleted ^4"..result.affectedRows.." post(s)^7 from database: time before automatic deletion exceed.")
        end
    end)
end)

-- What each player receives from an application. For the market, the seller's identifier
-- (the player's Rockstar license by default) is replaced by a "mine" flag: it used to be sent to everyone.
local function DataForPlayer(src, app, result)
    if app ~= "market" or type(result) ~= "table" then return result end
    local identifier = Config.Functions.GetIdentifier(src, Framework.GetPlayerFromId(src))
    local rows = {}
    for i, row in ipairs(result) do
        rows[i] = {
            id = row.id,
            title = row.title,
            description = row.description,
            mine = identifier ~= nil and row.seller == identifier
        }
    end
    return rows
end

local function SendAppData(src, app, result)
    TriggerClientEvent("cuchi_computer:getApplicationsData", src, app, DataForPlayer(src, app, result))
end

RegisterNetEvent("cuchi_computer:getApplicationsData", function(specifiedApplication)
    local _source = source
    if not specifiedApplication then
        for app, selections in pairs(appQueries) do
            if appCache[app].needsRefresh then
                MySQL.query("SELECT "..selections.." FROM computers_"..app, {}, function(result)
                    appCache[app] = { needsRefresh = false, result = result }
                    SendAppData(_source, app, result)
                end)
            else
                SendAppData(_source, app, appCache[app].result)
            end
        end
    else
        local knownAppQuery = appQueries[specifiedApplication]
        if knownAppQuery then -- prevent SQL injection
            if appCache[specifiedApplication].needsRefresh then
                MySQL.query("SELECT "..knownAppQuery.." FROM computers_"..specifiedApplication, {}, function(result)
                    appCache[specifiedApplication] = { needsRefresh = false, result = result }
                    SendAppData(_source, specifiedApplication, result)
                end)
            else
                SendAppData(_source, specifiedApplication, appCache[specifiedApplication].result)
            end
        end
    end
end)

local delay = {}
RegisterNetEvent("cuchi_computer:postMarket", function(title, description)
    local _source = source
    -- [SEC] tamanho das colunas (title 16, description 512) e sem HTML
    -- (sempre responde: a tela do cliente fica esperando a resposta)
    if not textoValido(title, 16, true) or not textoValido(description, 512, false) then
        TriggerClientEvent("cuchi_computer:response", _source, "market", "delay")
        return
    end
    local identifier = Config.Functions.GetIdentifier(_source, Framework.GetPlayerFromId(_source))
    if not identifier then TriggerClientEvent("cuchi_computer:response", _source, "market", "delay") return end

    if not delay[_source] or os.time() - delay[_source] > AppConfig.Market.delayBetweenEachPost then
        delay[_source] = os.time()
    else
        TriggerClientEvent("cuchi_computer:response", _source, "market", "delay")
        return
    end

    MySQL.query("SELECT COUNT(1) as posts FROM computers_market WHERE seller = ?", {identifier}, function(result)
        if result[1].posts >= AppConfig.Market.maxPosts then
            TriggerClientEvent("cuchi_computer:response", _source, "market", "max")
        else
            MySQL.insert("INSERT INTO computers_market (seller, title, description) VALUES (?,?,?)", {identifier, title, description}, function()
                appCache["market"].needsRefresh = true
                TriggerClientEvent("cuchi_computer:response", _source, "market", false)
            end)
        end
    end)
end)

RegisterNetEvent("cuchi_computer:delete", function(id)
    local _source = source
    local identifier = Config.Functions.GetIdentifier(_source, Framework.GetPlayerFromId(_source))

    MySQL.query("DELETE FROM computers_market WHERE id = ? AND seller = ?", {id, identifier}, function(result)
        if result.affectedRows > 0 then
            appCache["market"].needsRefresh = true
        end
        TriggerClientEvent("cuchi_computer:response", _source, "market", result.affectedRows ==  0 and "not_yours" or false)
    end)
end)

RegisterNetEvent("ccmp:createAccount", function(username, password)
    local _source = source
    -- [SEC] validação, limite (3 contas/10 min por jogador) e senha com hash
    if not SEC.pronto or not usuarioValido(username) or not senhaValida(password)
        or not dentroDoLimite(_source, 'criar', 3, 600) then
        TriggerClientEvent("cuchi_computer:response", _source, "mail", "used")
        return
    end
    local identifier = Config.Functions.GetIdentifier(_source, Framework.GetPlayerFromId(_source))
    if not identifier then TriggerClientEvent("cuchi_computer:response", _source, "mail", "used") return end

    MySQL.query("SELECT 1 FROM computers_mail_accounts WHERE username = ?", {username}, function(result)
        if #result > 0 then
            TriggerClientEvent("cuchi_computer:response", _source, "mail", "used")
        else
            MySQL.insert("INSERT INTO computers_mail_accounts (identifier,username,password) VALUES (?,?,?)", {identifier, username, GetPasswordHash(password)}, function()
                TriggerClientEvent("cuchi_computer:response", _source, "mail", false)
            end)
        end
    end)
end)

local connectedMail = {}
RegisterNetEvent("ccmp:mailConnect", function(username, password)
    local _source = source
    -- [SEC] 5 tentativas/min por jogador + 10/min por conta; compara com o hash
    if not SEC.pronto or not usuarioExistente(username) or not senhaValida(password)
        or not dentroDoLimite(_source, 'login', 5, 60) or not dentroDoLimite('conta', 'login:' .. username, 10, 60) then
        TriggerClientEvent("cuchi_computer:response", _source, "mail", "wrong")
        return
    end

    MySQL.query("SELECT id, password FROM computers_mail_accounts WHERE username = ?", {username}, function(result)
        local row = result and result[1]
        local ok = false
        if row then
            if ehHash(row.password) then
                ok = VerifyPasswordHash(password, row.password)
            elseif row.password == password then
                -- senha antiga que escapou da migração: confere e já troca por hash
                ok = true
                MySQL.update("UPDATE computers_mail_accounts SET password = ? WHERE id = ?", { GetPasswordHash(password), row.id })
            end
        end
        if not ok then
            TriggerClientEvent("cuchi_computer:response", _source, "mail", "wrong")
        else
            TriggerClientEvent("cuchi_computer:response", _source, "mail", false)
            connectedMail[_source] = username
        end
    end)
end)

AddEventHandler("playerDropped", function()
    connectedMail[source] = nil
end)

RegisterNetEvent("ccmp:mailSend", function(mailAddress, object, text, answerTo)
    local _source = source
    local sender = connectedMail[_source]
    -- [SEC] precisa estar logado; 1 e-mail a cada 5 s (máx. 20/10 min); tamanhos das colunas; sem HTML
    if not sender or (answerTo ~= nil and not tonumber(answerTo)) or not usuarioExistente(mailAddress) or not textoValido(object, 32, false) or not textoValido(text, 4096, true) then
        TriggerClientEvent("cuchi_computer:response", _source, "mail", "mail_error")
        return
    end
    if not dentroDoLimite(_source, 'envio', 1, 5) or not dentroDoLimite(_source, 'envio10m', 20, 600) then
        TriggerClientEvent("cuchi_computer:response", _source, "mail", "mail_error")
        return
    end

    MySQL.query("SELECT 1 FROM computers_mail_accounts WHERE username = ?", {mailAddress}, function(result)
        if #result == 0 then
            TriggerClientEvent("cuchi_computer:response", _source, "mail", "mail_error")
        else
            MySQL.insert("INSERT INTO computers_mail_mails (`from`,`to`,`object`,`text`,`answer_to`) VALUES (?,?,?,?,?)", {sender, mailAddress, object, text, answerTo}, function()
                TriggerClientEvent("cuchi_computer:response", _source, "mail", false)
            end)
        end
    end)
end)

RegisterNetEvent("ccmp:mailRefresh", function()
    local _source = source
    if connectedMail[_source] ~= nil then
        MySQL.query("SELECT * FROM computers_mail_mails WHERE `from` = ? OR `to` = ?", {connectedMail[_source], connectedMail[_source]}, function(result)
            TriggerLatentClientEvent("cuchi_computer:getApplicationsData", _source, 8192 * 2, "mail", result)
        end)
    end
end)

RegisterNetEvent("ccmp:readMail", function(id)
    local _source = source
    if connectedMail[_source] ~= nil then
        MySQL.query("UPDATE computers_mail_mails SET `read` = 1 WHERE `to` = ? AND (`id` = ? OR `answer_to` = ?)", {connectedMail[_source], id, id})
    end
end)
