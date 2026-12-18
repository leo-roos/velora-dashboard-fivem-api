-- local data = {
--     version = 2,
--     serverSlots = 64,

--     players = {
--         -- {
--         --     name = "Leo",
--         --     id = 1,
--         --     staff = true,
--         --     character = {
--         --         firstName = "Leo",
--         --         lastName = "Andersson",
--         --     },
--         -- },
--     },

--     recentKicks = {
--         {
--             name = "Leo",
--             id = 1,
--             staff = true,
--         },
--     },

--     recentBans = {
--         {
--             name = "Leo",
--             id = 1,
--             staff = true,
--         },
--     },

--     recentDisconnections = {
--         {
--             name = "Leo",
--             id = 1,
--             staff = true,
--         },
--     },

--     activeCommunityService = {
--         {
--             name = "Leo",
--             id = 1,
--             staff = true,
--         },
--     },

--     recentStaffActions = {
--         {
--             name = "Leo",
--             id = 1,
--             staff = true,
--         },
--     },
-- }

-- SetHttpHandler(function(request, response)
--     print(("Incoming request: %s %s"):format(
--         request.method,
--         request.path
--     ))

--     if request.method == "GET" and request.path == "/ping" then
--         response.writeHead(200, {
--             ["Content-Type"] = "text/plain; charset=utf-8"
--         })

--         response.send("pong")
--         return;
--     end

--     if (request?.headers?.Authorization or "") ~= ("Bearer " .. API_KEY) then
--         response.writeHead(401, {
--             ["Content-Type"] = "application/json; charset=utf-8"
--         })

--         response.send(json.encode({
--             error = "INVALID_API_KEY",
--             message = "You have given an invalid API Key. If you are not the server owner please contact them."
--         }))
--         return;
--     end

--     if request.method == "GET" and string.find(request.path, "/api/data") then
--         response.writeHead(200, {
--             ["Content-Type"] = "application/json; charset=utf-8"
--         })

--         local version = string.match(request.path, "version=(%d+)")
--         if version ~= data.version then
--             response.send(json.encode(data))
--         end
--         return;
--     end

--     response.writeHead(404, {
--         ["Content-Type"] = "text/plain; charset=utf-8"
--     })

--     response.send("Not found")
-- end)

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
            message = "You have given an invalid API Key. If you are not the server owner please contact them."
        }))
        return;
    end

    if request.method == "POST" and string.find(request.path, "/api/action") then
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
            if (payload.playerId) then
                xPlayer = ESX.GetPlayerFromId(payload.playerId)
                if (not xPlayer) then
                    successful = false
                    errorMessage = "INVAID_PLAYER_ID"
                    goto continue
                end
            end

            print("Action:", payload.action)
            print("Player ID:", payload.playerId)
            if payload.action == "modify-account" then
                payload.value = tonumber(payload.value);

                local okValues = {money = true, bank = true, black_money = true}
                if (okValues[payload.type] and payload.value >= 0) then
                    xPlayer.setAccountMoney(payload.type, payload.value)
                end

                print("Account type:", payload.type)
                print("Value:", payload.value)
            elseif payload.action == "modify-job" then
                xPlayer.setJob(payload.job, payload.grade)

                print("Job name:", payload.job)
                print("Job grade:", payload.grade)
            elseif payload.action == "modify-inventory" then
                print("Items changed:", json.encode(payload.changed))
                for k,item in pairs(payload.changed) do
                    local xPlayerItem = xPlayer.getInventoryItem(item.name);
                    print(xPlayer.canCarryItem(item.name, tonumber(item.value)))
                    if not xPlayer.canCarryItem(item.name, tonumber(item.value)) then
                        successful = false
                        errorMessage = "CANNOT_CARRY_INVENTORY_ITEM"
                        errorData = {
                            item = item.name
                        }
                        goto continue
                    end
                    if xPlayerItem.count ~= tonumber(item.value) then
                        xPlayer.setInventoryItem(item.name, tonumber(item.value))
                    end
                end
            elseif payload.action == "ban-player" then
                print("Ban reason:", payload.reason);
                print("Ban length (hours):", payload.time);
                print("Additional info:", payload.additional_info);

                successMessage = "Player banned";
                successData = {
                    code = "PLAYER_BANNED",
                }
            elseif payload.action == "kick-player" then
                print("Kick reason:", payload.reason);
                print("Additional info:", payload.additional_info);

                successMessage = "Player kicked";
                successData = {
                    code = "PLAYER_KICKED",
                }
            elseif payload.action == "heal-player" then
                local ped = GetPlayerPed(payload.playerId);
                if ped ~= 0 and DoesEntityExist(ped) then
                    local health = GetEntityHealth(ped);
                    local maxHealth = GetEntityMaxHealth(ped);
                    if (health < maxHealth) then
                        TriggerClientEvent("velora:heal-player", payload.playerId)
                    end

                    successMessage = "Player healed";
                    successData = {
                        code = "PLAYER_HEALED",
                    }
                else

                end
            elseif payload.action == "armour-player" then
                successMessage = "Player given armour";
                successData = {
                    code = "PLAYER_GIVEN_ARMOUR",
                }
            else
                print(json.encode(payload, {indent=true}))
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
            response.send(json.encode({
                ok = true,
                message = successMessage,
                data = successData,
            }))

            sendData()
        end)
        return;
    end

    response.writeHead(404, {
        ["Content-Type"] = "text/plain; charset=utf-8"
    })
    response.send("Not found");
end)

local data;
local cachedData;
local content = LoadResourceFile(GetCurrentResourceName(), "cachedData.json");
local decoded = json.decode(content);
if decoded ~= nil then
    data = decoded;
end

function sendData()
    data.version += 1;
    data.players = {};
    data.jobs = {}

    for k, v in pairs(ESX.GetExtendedPlayers()) do
        local playerData = {};
        playerData.name = GetPlayerName(v.playerId)
        playerData.id = v.playerId
        -- playerData.staff = true
        playerData.character = {
            firstName = v.get("firstName"),
            lastName = v.get("lastName"),
        }

        local ped = GetPlayerPed(v.playerId);
        local health = GetEntityHealth(ped);
        local maxHealth = GetEntityMaxHealth(ped);
        playerData.health = health;
        playerData.maxHealth = maxHealth;

        local job = v.getJob();
        playerData.job = {
            gradeName = job.grade_name,
            label = job.label,
            gradeSalary = v.grade_salary,
            grade = job.grade,
            type = job.type,
            name = job.name,
            onDuty = job.onDuty,
            gradeLabel = job.grade_label,
        }

        local inventory = {}
        for k,v in pairs(v.getInventory()) do
            table.insert(inventory, {
                name = v.name,
                label = v.label,
                value = v.count,
            })
        end
        playerData.inventory = inventory;

        local accounts = v.getAccounts();
        playerData.accounts = {};
        for k,account in pairs(accounts) do
            local accountData = {
                label = account.label,
                name = account.name,
                value = account.money,
            }
            playerData.accounts[account.name] = accountData;
        end

        table.insert(data.players, playerData);
    end

    local recentData = {};
    for k,v in pairs(data.players) do
        table.insert(recentData, {
            name = v.name,
            id = v.id
        })
    end
    data.recentKicks = recentData;
    data.recentStaffActions = recentData;
    data.recentDisconnections = recentData;
    data.recentBans = recentData;
    data.activeCommunityService = recentData;

    for k,v in pairs(ESX.GetJobs()) do
        local grades = {}

        for k2,v2 in pairs(v.grades) do
            table.insert(grades, {
                id = v2.id,
                name = v2.name,
                label = v2.job_name,
                salary = v2.salary,
                grade = v2.grade
            })
        end

        table.insert(data.jobs, {
            name = v.name,
            label = v.label,
            grades = grades
        })
    end

    -- print(json.encode(data, {indent=true}))

    SaveResourceFile(GetCurrentResourceName(), "cachedData.json", json.encode(data, {indent=true}), -1)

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
    while true do
        Citizen.Wait(1000)
        sendData();
    end
end)