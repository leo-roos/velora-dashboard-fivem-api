function getPlayerByIdentifier(identifier)
    local result = MySQL.single.await([[
        SELECT 
            p.player_id,
            p.license,
            p.name,
            JSON_OBJECTAGG(i.type, i.identifier) AS identifiers
        FROM velora_dashboard_players p
        INNER JOIN velora_dashboard_player_identifiers search_i 
            ON p.player_id = search_i.player_id
        LEFT JOIN velora_dashboard_player_identifiers i 
            ON p.player_id = i.player_id
        WHERE search_i.identifier = ?
        GROUP BY p.player_id, p.license
    ]], {identifier});

    return result;
end

function getPlayerByPlayerId(playerId)
    local result = MySQL.single.await([[
        SELECT 
            p.player_id,
            p.license,
            p.name,
            JSON_OBJECTAGG(i.type, i.identifier) AS identifiers
        FROM velora_dashboard_players p
        INNER JOIN velora_dashboard_player_identifiers search_i 
            ON p.player_id = search_i.player_id
        LEFT JOIN velora_dashboard_player_identifiers i 
            ON p.player_id = i.player_id
        WHERE search_i.player_id = ?
        GROUP BY p.player_id, p.license
    ]], {playerId});

    return result;
end

function saveIdentifiers(playerId)
    local num = GetNumPlayerIdentifiers(playerId);
    local ids = {};
    local license;
    for i = 0, num - 1 do
        local id = GetPlayerIdentifier(playerId, i);
        local type = string.match(id, "^([^:]+):");
        if type then
            if type ~= "ip" then
                table.insert(ids, {
                    type = type,
                    value = id,
                })
                if type == "license" then
                    license = id;
                end
            end
        end
    end

    if not license then return end

    local playerName = GetPlayerName(playerId)

    local playerId = MySQL.insert.await([[
        INSERT into `velora_dashboard_players` (license)
        VALUES (?)
        ON DUPLICATE KEY UPDATE player_id = LAST_INSERT_ID(player_id), name = ?
    ]], {license, playerName})

    if not playerId or #ids == 0 then return end

    local queries = {};
    for k,v in pairs(ids) do
        table.insert(queries, {
            playerId,
            v.type,
            v.value,
        })
    end

    MySQL.prepare.await([[
        INSERT INTO `velora_dashboard_player_identifiers` (player_id, type, identifier)
        VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE identifier = VALUES(identifier)
    ]], queries)
end

-- Citizen.CreateThread(function()
--     saveIdentifiers(1);
--     local identifiers = getPlayerByIdentifier("license:fa27892cd1853dea4d7164f629aa530909d12ba7")
--     print(identifiers);
--     print(json.encode(identifiers));
-- end)

function getBannedMessage(banData, staff)
    local bannedTill = tonumber(banData.banned_till)
    local diff = bannedTill - os.time()

    local ban_expires_date = os.date("%Y-%m-%d %H:%M:%S", bannedTill)
    
    if diff <= 0 then
        return "0"
    end

    local units = {
        { name = "year",   seconds = 31536000 },
        { name = "month",  seconds = 2592000 },
        { name = "day",    seconds = 86400 },
        { name = "hour",   seconds = 3600 },
        { name = "minute", seconds = 60 },
        { name = "second", seconds = 1 }
    }

    local timeLeftLabel;
    for _, unit in ipairs(units) do
        local value = math.floor(diff / unit.seconds)
        if value >= 1 then
            timeLeftLabel = value .. " " .. unit.name .. (value > 1 and "s" or "")
            break;
        end
    end

    return string.format([[
    

    You are banned from this server.
    Banned by: %s
    Ban reason: %s
    Ban expires: %s (expires in %s)]], staff.name, banData.ban_reason, ban_expires_date, timeLeftLabel);
end

local connectingPlayers = {};
AddEventHandler("playerConnecting", function(name, setKickReason, deferrals)
    local player = source
    local license = GetPlayerIdentifierByType(player, "license")
    deferrals.defer()

    Wait(0) -- mandatory wait!

    if not license then
        deferrals.done("Could not find your license.")
    end

    deferrals.update(string.format("Hello %s. Your license is being checked.", name))
    
    Wait(0) -- mandatory wait!

    saveIdentifiers(player);
    local playerId = getPlayerByIdentifier(license);
    
    local row = MySQL.single.await([[
        SELECT *
        FROM velora_dashboard_bans
        WHERE player_id = ?
        AND banned_till > ?
        AND active = 1
        LIMIT 1
    ]], {
        playerId?.player_id, os.time()
    })

    if row then
        local staff = {
            name = "staff"
        }
        if row.staff then
            staff = getPlayerByPlayerId(row.staff);
        end

        local banMessage = getBannedMessage(row, staff);

        if banMessage == "0" then
            deferrals.done();
            connectingPlayers[tostring(player)] = {
                name = name,
                license = license,
                playerId = playerId,
            };
            sendData();
            return;
        end
    
        deferrals.done(banMessage)
    else
        deferrals.done();
        connectingPlayers[tostring(player)] = {
            name = name,
            license = license,
            playerId = playerId,
        };
        sendData();
    end
end)

AddEventHandler("playerJoining", function(oldId)
    connectingPlayers[tostring(oldId)] = nil;
    sendData();
end)

AddEventHandler("playerDropped", function(reason)
    connectingPlayers[tostring(source)] = nil;
    sendData();
end)

SetHttpHandler(function(request, response)
    print(("Incoming request: %s %s"):format(
        request.method,
        request.path
    ))

    if (request?.headers?.Authorization or "") ~= ("Bearer " .. API_KEY) then
        response.writeHead(401, {
            ["Content-Type"] = "application/json; charset=utf-8"
        })

        response.send(json.encode({
            error = "INVALID_API_KEY",
            message = "Invalid API key."
        }))
        return;
    end

    if request.method == "POST" and request.path == "/api/get-player" then
        request.setDataHandler(function(body)
            local success, payload = pcall(json.decode, body or "")

            if not success or type(payload) ~= "table" then
                response.writeHead(400, {
                    ["Content-Type"] = "application/json; charset=utf-8"
                })
                response.send(json.encode({
                    error = "INVALID_JSON"
                }))
                return
            end
            
            local successMessage, successData;
            local row;
            if not payload?.discord_id then
                successMessage = "Invalid discord id provided";
                goto continue;
            end

            row = MySQL.single.await([[
                SELECT player_account.*
                    FROM `velora_dashboard_player_identifiers` as player_identifier
                INNER JOIN velora_dashboard_accounts player_account 
                    ON player_identifier.player_id = player_account.player_id
                WHERE player_identifier.type = ? AND player_identifier.identifier = ? LIMIT 1
            ]], {
                "discord", "discord:"..payload.discord_id;
            })

            if not row then
                successMessage = "Discord account not linked to FiveM server";
                goto continue;
            end

            successData = {
                permissions = row.permissions,
                player_id = row.player_id,
                account_id = row.account_id,
                name = row.name,
            }

            ::continue::

            response.writeHead(200, {
                ["Content-Type"] = "application/json; charset=utf-8"
            })

            response.send(json.encode({
                ok = true,
                message = successMessage,
                data = successData,
            }))
        end)
    elseif request.method == "POST" and string.find(request.path, "/api/action") then
        request.setDataHandler(function(body)
            local success, payload = pcall(json.decode, body or "")

            if not success or type(payload) ~= "table" then
                response.writeHead(400, {
                    ["Content-Type"] = "application/json; charset=utf-8"
                })
                response.send(json.encode({
                    error = "INVALID_JSON"
                }))
                return
            end

            local xPlayer, successful;
            local errorMessage, errorData;
            local successMessage = "Request received";
            local successData;
            local actionId;
            local targetData;
            local logData, shouldLogAction;
            local banId;
            local ped, health, maxHealth, armour, maxArmour;
            if (payload.playerId) then
                xPlayer = ESX.GetPlayerFromId(payload.playerId)
                if (not xPlayer) then
                    successful = false
                    errorMessage = "INVAID_PLAYER_ID"
                    goto continue
                end

                targetData = getPlayerByIdentifier(GetPlayerIdentifierByType(payload.playerId, "discord"));

                print(json.encode(targetData))

                if not targetData then
                    errorMessage = "TARGET_NOT_LINKED_DISCORD";
                    goto continue;
                end
            end

            print("Action:", payload.action)
            print("Player ID:", payload.playerId)

            if payload.action == "heal-player" or payload.action == "armour-player" or payload.action == "revive-player" or payload.action == "kill-player" then
                ped = GetPlayerPed(payload.playerId);
                if ped ~= 0 and DoesEntityExist(ped) then
                    health = GetEntityHealth(ped);
                    maxHealth = GetEntityMaxHealth(ped);
                    armour = GetPedArmour(ped);
                    maxArmour = GetPlayerMaxArmour(payload.playerId);
                else
                    ped = nil;
                end
            end

            if payload.action == "modify-account" then
                payload.value = tonumber(payload.value);

                local okValues = {money = true, bank = true, black_money = true}
                if (okValues[payload.type] and payload.value >= 0) then
                    local oldAccount = xPlayer.getAccount(payload.type);
                    xPlayer.setAccountMoney(payload.type, payload.value)

                    shouldLogAction = true;
                    logData = {
                        accountName = payload.type,
                        oldValue = oldAccount.money,
                        newValue = payload.value,
                    };

                    successMessage = "Player money modified";
                    successData = {
                        code = "PLAYER_MONEY_MODIFIED",
                    }
                end

                print("Account type:", payload.type)
                print("Value:", payload.value)
            elseif payload.action == "modify-job" then
                local oldJob = xPlayer.getJob();
                xPlayer.setJob(payload.job, payload.grade)

                shouldLogAction = true;
                logData = {
                    oldJobName = oldJob.name,
                    oldJobGrade = oldJob.grade,
                    newJobName = payload.job,
                    newJobGrade = payload.grade,
                };

                successMessage = "Player job modified";
                successData = {
                    code = "PLAYER_JOB_MODIFIED",
                }

                print("Job name:", payload.job)
                print("Job grade:", payload.grade)
            elseif payload.action == "modify-inventory" then
                print("Items changed:", json.encode(payload.changed))
                shouldLogAction = true;
                logData = {
                    itemsModified = {}
                };

                successMessage = "Player inventory modified";
                successData = {
                    code = "PLAYER_INVENTORY_MODIFIED",
                }

                for k,item in pairs(payload.changed) do
                    local xPlayerItem = xPlayer.getInventoryItem(item.name);
                    if xPlayer.canCarryItem(item.name, tonumber(item.value)) and xPlayerItem.count ~= tonumber(item.value) then
                        xPlayer.setInventoryItem(item.name, tonumber(item.value))

                        table.insert(logData.itemsModified, {
                            itemName = item.name,
                            oldAmount = tonumber(xPlayerItem.count),
                            newAmount = tonumber(item.value)
                        })
                    end
                end
            elseif payload.action == "ban-player" then
                print("Ban reason:", payload.reason);
                print("Ban length (hours):", payload.time);
                print("Additional info:", payload.additional_info);

                local playerLicense = GetPlayerIdentifierByType(payload.playerId, "license");
                local playerId = getPlayerByIdentifier(playerLicense);
                if not playerId and not playerId?.player_id then
                    successful = false
                    errorMessage = "INVAID_PLAYER_ID"
                    goto continue
                end

                local timeNow = os.time();
                local timestamp = os.time() + payload.time * 60 * 60;
                if (timestamp < timeNow) then return end

                banId = MySQL.insert.await('INSERT INTO `velora_dashboard_bans` (`player_id`, `staff_id`, `banned_till`, `ban_reason`, `additional_info`) VALUES (?, ?, ?, ?, ?)', {
                    playerId.player_id, staffId?.player_id or playerId.player_id, timestamp, payload.reason, payload.additional_info
                })

                DropPlayer(payload.playerId, "You have been banned.")

                shouldLogAction = true;

                successMessage = "Player banned";
                successData = {
                    code = "PLAYER_BANNED",
                }

                refreshBans();
            elseif payload.action == "kick-player" then
                print("Kick reason:", payload.reason);
                print("Additional info:", payload.additional_info);

                if (payload.additional_info == "") then
                    payload.additional_info = nil;
                end

                shouldLogAction = true;
                logData = {
                    kickReason = payload.reason,
                    additionalInfo = payload.additional_info,
                };

                successMessage = "Player kicked";
                successData = {
                    code = "PLAYER_KICKED",
                }
            elseif payload.action == "kill-player" and ped then
                print(health)
                if (health ~= 0) then
                    TriggerClientEvent("velora:kill-player", payload.playerId)

                    successMessage = "Player killed";
                    successData = {
                        code = "PLAYER_KILLED",
                    }

                    shouldLogAction = true;
                    logData = {
                        oldHealthPercent = health/maxHealth, -- percentage (0-100)
                        newHealthPercent = 100,
                        oldArmourPercent = armour/maxArmour, -- percentage (0-100)
                        newArmourPercent = 100
                    }
                else
                    successMessage = "Player already dead";
                    successData = {
                        code = "PLAYER_ALREADY_DEAD",
                    }
                end
            elseif payload.action == "revive-player" and ped then
                if (Player(payload.playerId).state.isDead) then
                    TriggerClientEvent("esx_ambulancejob:revive", payload.playerId)

                    successMessage = "Player revived";
                    successData = {
                        code = "PLAYER_REVIVED",
                    }

                    shouldLogAction = true;
                    logData = {
                        oldHealthPercent = health/maxHealth, -- percentage (0-100)
                        newHealthPercent = 100,
                        oldArmourPercent = armour/maxArmour, -- percentage (0-100)
                        newArmourPercent = 100
                    }
                else
                    successMessage = "Player already alive";
                    successData = {
                        code = "PLAYER_ALREADY_ALIVE",
                    }
                end
            elseif payload.action == "heal-player" and ped then
                if (health < maxHealth) then
                    TriggerClientEvent("velora:heal-player", payload.playerId)

                    successMessage = "Player healed";
                    successData = {
                        code = "PLAYER_HEALED",
                    }

                    shouldLogAction = true;
                    logData = {
                        oldHealthPercent = health/maxHealth, -- percentage (0-100)
                        newHealthPercent = 100
                    }
                else
                    successMessage = "Player already healed";
                    successData = {
                        code = "PLAYER_ALREADY_HEALED",
                    }
                end
            elseif payload.action == "armour-player" and ped then
                if (armour < maxArmour) then
                    SetPedArmour(ped, maxArmour);

                    successMessage = "Player given armour";
                    successData = {
                        code = "PLAYER_GIVEN_ARMOUR",
                    }

                    shouldLogAction = true;
                    logData = {
                        oldArmourPercent = armour/maxArmour, -- percentage (0-100)
                        newArmourPercent = 100
                    }
                else
                    successMessage = "Player already given armour";
                    successData = {
                        code = "PLAYER_ALREADY_GIVEN_ARMOUR",
                    }
                end
            elseif payload.action == "change-ban-data" then
                if not payload.actionId then
                    successful = false
                    errorMessage = "INVALID_ACTION_ID"
                    goto continue;
                end
                
                local invalid = false;
                if payload.newReason then
                    if type(payload.newReason) ~= "string" or #payload.newReason == 0 or #payload.newReason > 255 then
                        invalid = "INVALID_BAN_REASON";
                    end
                elseif payload.newDate then
                    if (payload.newDate < os.time()) then 
                        invalid = "INVALID_TIME"
                    end
                elseif payload.active then
                    local number = tonumber(payload.active);
                    if number ~= 0 and number ~= 1 then
                        invalid = "INVALID_DATA"
                    end
                else
                    invalid = "INVALID_DATA"
                end

                if invalid then
                    successful = false;
                    errorMessage = invalid;
                    goto continue;
                end

                local banData = MySQL.single.await('SELECT id, banned_till, ban_reason, additional_info, active FROM `velora_dashboard_bans` WHERE `action_id` = ? LIMIT 1', {
                    payload.actionId
                })

                if not banData then
                    successful = false
                    errorMessage = "INVALID_ACTION_ID"
                    goto continue;
                end

                local response = MySQL.rawExecute.await('UPDATE velora_dashboard_bans SET ban_reason = ?, banned_till = ?, active = ? WHERE action_id = ?', {
                    payload.newReason or banData.ban_reason, payload.newDate or banData.banned_till, payload.active or banData.active, payload.actionId
                })

                if response?.changedRows == 1 then
                    shouldLogAction = true;
                    logData = {
                        banId = banData.id
                    }

                    if payload.newReason then
                        logData.oldBanReason = banData.ban_reason;
                        logData.newBanReason = payload.newReason;
                    end

                    if payload.newDate then
                        logData.oldBanDate = banData.banned_till;
                        logData.newBanDate = payload.newDate;
                    end

                    if payload.active then
                        logData.oldBanActive = banData.active;
                        logData.newBanActive = payload.active;
                    end

                    successMessage = "Successfully changed ban data";
                    successData = {
                        code = "CHANGED_BAN_DATA",
                    }

                    refreshBans();
                else
                    successful = false
                    errorMessage = "INVALID_ACTION_ID"
                    goto continue;
                end
            elseif payload.action == "change-admin-account-data" then
                if not payload.account_id or not payload.player_id then
                    successful = false
                    errorMessage = "INVALID_ACCOUNT_ID"
                    goto continue;
                end

                local accountData;
                for k,v in pairs(data.adminAccounts) do
                    if v.account_id == payload.account_id and v.player_id == payload.player_id then
                        accountData = v;
                        break;
                    end
                end

                local invalid = false;
                if not accountData then
                    invalid = "INVALID_ACCOUNT_ID"
                end
                
                if payload.newName then
                    if type(payload.newName) ~= "string" or #payload.newName == 0 or #payload.newName > 255 then
                        invalid = "INVALID_ACCOUNT_NAME";
                    end
                end
                if payload.newPermissions and accountData?.permissions then
                    local diff = find_diff(payload.newPermissions, accountData.permissions)
                    if not diff then
                        invalid = "INVALID_ACCOUNT_PERMISSIONS";
                    end
                end
                if not payload.newName and not payload.newPermissions then
                    invalid = "INVALID_DATA"
                end

                if invalid then
                    successful = false;
                    errorMessage = invalid;
                    goto continue;
                end

                local response = MySQL.rawExecute.await('UPDATE velora_dashboard_accounts SET name = ?, permissions = ? WHERE account_id = ?', {
                    payload.newName or accountData.account_name, payload.newPermissions and json.encode(payload.newPermissions) or json.encode(accountData.permissions), accountData.account_id
                })

                if response?.changedRows == 1 then
                    targetData = getPlayerByPlayerId(payload.player_id);
                
                    shouldLogAction = true;
                    logData = {
                        accountId = accountData.account_id
                    }

                    if payload.newName then
                        logData.oldAccountName = accountData.account_name;
                        logData.newAccountName = payload.newName;
                    end

                    if payload.newPermissions then
                        logData.oldAccountPermissions = accountData.permissions;
                        logData.newAccountPermissions = payload.newPermissions;
                    end

                    successMessage = "Successfully changed account data";
                    successData = {
                        code = "CHANGED_ACCOUNT_DATA",
                    }

                    refreshBans();
                else
                    successful = false
                    errorMessage = "INVALID_ACCOUNT_ID"
                    goto continue;
                end
            else
                print(json.encode(payload, {indent=true}))
            end

            print(json.encode(payload, {indent=true}))
            -- print(json.encode(logData))
            if shouldLogAction then
                actionId = MySQL.insert.await([[
                    INSERT INTO `velora_dashboard_logs`
                        (`target_id`, `staff_id`, `action_date`, `type`, `data`)
                    VALUES (?, ?, ?, ?, ?)
                ]], {
                    targetData?.player_id,
                    payload.staff_id,
                    os.time(),
                    payload.action,
                    logData and json.encode(logData) or nil
                })

                if banId then
                    local response = MySQL.rawExecute.await('UPDATE velora_dashboard_bans SET action_id = ? WHERE id = ?', {
                        actionId, banId
                    })
                    print(json.encode(response))
                end
            end

            ::continue::

            response.writeHead(200, {
                ["Content-Type"] = "application/json; charset=utf-8"
            })

            if not successful and errorMessage then
                print(json.encode(errorData))
                print("Error: ^1", errorMessage, "^7")
                response.send(json.encode({
                    error = errorMessage,
                    data = errorData,
                }))
                return;
            end

            sendData();

            response.send(json.encode({
                ok = true,
                message = successMessage,
                data = successData,
            }))
        end)
    else
        response.writeHead(404, {
            ["Content-Type"] = "text/plain; charset=utf-8"
        })
        response.send("Not found");
    end
end)

data = {};
local cachedData = nil;

local content = LoadResourceFile(GetCurrentResourceName(), "cachedData.json")
if content then
    local decoded = json.decode(content)
    if decoded ~= nil then
        data = decoded
        -- Deep copy the initial state into cachedData
        cachedData = json.decode(content) 
    end
end

local bans = {}
function refreshBans()
    local newBans = {}
    local banRows = MySQL.query.await([[
        SELECT
            bans.*,
            player.name AS player_name,
            staff.name AS staff_name
        FROM `velora_dashboard_bans` AS bans
        LEFT JOIN `velora_dashboard_players` AS player
            ON player.player_id = bans.player_id
        LEFT JOIN `velora_dashboard_players` AS staff
            ON staff.player_id = bans.staff_id
        ORDER BY bans.action_id ASC
    ]])

    if banRows then
        for _, v in ipairs(banRows) do
            table.insert(newBans, v)
        end
    end

    bans = newBans
end

local cachedPlayerData = {};
local serverAccounts = ESX.GetConfig("Accounts");
for k,v in pairs(serverAccounts) do
    v.round = nil
end


function sendData()
    local currentData = {
        players = {},
        jobs = {},
        logs = {},
        serverSlots = GetConvarInt('sv_maxclients', 10),
        moneyAccounts = serverAccounts,
        items = {},
        adminAccounts = {},
    }

    local playerDatas = {};
    for k,v in pairs(connectingPlayers) do
        local id = tonumber(k);

        local playerData = {
            name = v.name,
            id = id,
            online = false,
            connecting = true,
        }

        if not cachedPlayerData[v.license] then
            local player = getPlayerByIdentifier(v.license);
            player.identifiers = json.decode(player.identifiers);
            cachedPlayerData[v.license] = player;
        end
        playerData.identifiers = cachedPlayerData[v.license].identifiers;
        playerData.player_id = cachedPlayerData[v.license].player_id;

        playerDatas[tostring(id)] = playerData;
    end

    for k,v in pairs(GetPlayers()) do
        local playerData = {
            name = GetPlayerName(v),
            id = v,
            online = false,
            connecting = true,
        }

        local license = GetPlayerIdentifierByType(v, "license");
        if not cachedPlayerData[license] then
            local player = getPlayerByIdentifier(license);
            player.identifiers = json.decode(player.identifiers);
            cachedPlayerData[license] = player;
        end
        playerData.identifiers = cachedPlayerData[license].identifiers;
        playerData.player_id = cachedPlayerData[license].player_id;

        playerDatas[tostring(v)] = playerData;
    end

    for k,v in pairs(ESX.GetExtendedPlayers()) do
        local playerData = playerDatas[tostring(v.playerId)] or {};
        
        playerData.online = true;
        playerData.connecting = false;
        playerData.character = {
            firstName = v.get("firstName"),
            lastName = v.get("lastName"),
        }

        local ped = GetPlayerPed(v.playerId);
        local health = GetEntityHealth(ped);
        local maxHealth = GetEntityMaxHealth(ped);
        playerData.health = health;
        playerData.max_health = maxHealth;

        local job = v.getJob();
        playerData.job = {
            name = job.name,
            grade = job.grade,
        }

        local inventory = {}
        for k,v in pairs(v.getInventory()) do
            if v.count > 0 then
                inventory[v.name] = v.count
            end
        end
        playerData.inventory = inventory;

        local accounts = v.getAccounts();
        playerData.accounts = {};
        for k,account in pairs(accounts) do
            playerData.accounts[account.name] = account.money;
        end
    end

    for k,v in pairs(playerDatas) do
        table.insert(currentData.players, v)
    end

    local recentData = {}
    for _, p in pairs(currentData.players) do
        table.insert(recentData, {
            name = p.name,
            id = p.id
        })
    end
    currentData.recentKicks = recentData
    currentData.recentStaffActions = recentData
    currentData.recentDisconnections = recentData
    currentData.bans = bans
    currentData.activeCommunityService = recentData

    local response = MySQL.query.await([[
        SELECT 
            log.*,
            target.name AS target_name,
            staff.name AS staff_name
        FROM `velora_dashboard_logs` AS log
        LEFT JOIN `velora_dashboard_players` AS target
            ON log.target_id = target.player_id
        LEFT JOIN `velora_dashboard_players` AS staff
            ON log.staff_id = staff.player_id
    ]])

    for _, v in pairs(response) do
        local logData = v;
        if v.type == "ban-player" then
            local banData = MySQL.single.await('SELECT id, banned_till, ban_reason, additional_info, active FROM `velora_dashboard_bans` WHERE `action_id` = ? LIMIT 1', {
                v.action_id
            })
            logData.actionData = banData;
        end

        if not logData then
            logData = v;
        end

        if logData.data then
            logData.data = json.decode(logData.data);
        end

        logData.type = v.type
        table.insert(currentData.logs, logData)
    end

    for k,v in pairs(ESX.GetJobs()) do
        local grades = {}

        for _,v2 in pairs(v.grades) do
            grades[tostring(v2.grade)] = {
                name = v2.name,
                label = v2.label,
                salary = v2.salary,
                grade = v2.grade
            }
        end

        currentData.jobs[v.name] = {
            name = v.name,
            label = v.label,
            type = v.type or nil,
            grades = grades
        }
    end

    for k,v in pairs(ESX.GetItems()) do
        currentData.items[k] = {
            name = k,
            label = v.label
        }
    end

    local rows = MySQL.query.await([[
        SELECT 
            player_account.account_id,
            player_account.player_id,
            player_account.name as account_name,
            player_account.permissions,
            player.name as player_name
        FROM `velora_dashboard_accounts` as player_account
        INNER JOIN velora_dashboard_players player
            ON player.player_id = player_account.player_id
    ]], {})
    for k,v in pairs(rows) do
        v.permissions = json.decode(v.permissions);
        table.insert(currentData.adminAccounts, v);
    end

    table.sort(currentData.players, function(a, b) return (a.id or 0) < (b.id or 0) end)
    table.sort(currentData.adminAccounts, function(a, b) return (a.account_id or 0) < (b.account_id or 0) end)

    for _, p in ipairs(currentData.players) do
        if p.inventory then
            table.sort(p.inventory, function(a, b) return a < b end)
        end
    end

    table.sort(currentData.jobs, function(a, b) return (a.name or "") < (b.name or "") end)
    for _, job in ipairs(currentData.jobs) do
        table.sort(job.grades, function(a, b) return (a.grade or 0) < (b.grade or 0) end)
    end

    local normalizedCurrent = json.decode(json.encode(currentData))

    if cachedData ~= nil then
        local prevVersion = cachedData.version
        cachedData.version = nil
        
        local diff = find_diff(normalizedCurrent, cachedData)
        cachedData.version = prevVersion

        if diff == nil then
            return -- 100% identical, do nothing!
        else
            print("Data changed at: ^7" .. diff)
        end
    end

    currentData.version = (data.version or 0) + 1
    data = currentData
    cachedData = deep_clone(currentData)

    local encodedData = json.encode(data, { indent = true })
    SaveResourceFile(GetCurrentResourceName(), "cachedData.json", encodedData, -1)

    -- print("\n\n\n\n")
    -- print("new request")
    PerformHttpRequest("100.98.69.38:5173/velora-dashboard/api/server/update/",
        function(errorCode, resultData, resultHeaders, errorData)
            -- print("\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n")
            -- print("errorCode: " .. json.encode(errorCode));
            -- print("resultData: " .. json.encode(resultData));
            -- print("resultHeaders: " .. json.encode(resultHeaders));
            -- print("errorData: " .. json.encode(errorData));
        end, "POST", json.encode({ data = data }), {
        ["Content-Type"] = "application/json",
        ["Authorization"] = "Bearer " .. API_KEY
    })
    -- PerformHttpRequest("100.75.143.1:5173/velora-dashboard/api/server/update/",
    --     function(errorCode, resultData, resultHeaders, errorData)
    --         -- print("\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n")
    --         -- print("errorCode: " .. json.encode(errorCode));
    --         -- print("resultData: " .. json.encode(resultData));
    --         -- print("resultHeaders: " .. json.encode(resultHeaders));
    --         -- print("errorData: " .. json.encode(errorData));
    --     end, "POST", json.encode({ data = data }), {
    --     ["Content-Type"] = "application/json",
    --     ["Authorization"] = "Bearer " .. API_KEY
    -- })
end

Citizen.CreateThread(function()
    refreshBans();
    while true do
        Citizen.Wait(1000)
        sendData();
    end
end)