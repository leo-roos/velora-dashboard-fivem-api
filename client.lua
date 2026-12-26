RegisterNetEvent("velora:heal-player", function()
    local ped = PlayerPedId();
    local health = GetEntityHealth(ped)
    local maxHealth = GetEntityMaxHealth(ped)

    if health < maxHealth then
        SetEntityHealth(ped, maxHealth)
    end
end)

RegisterNetEvent("velora:kill-player", function()
    local ped = PlayerPedId();
    SetEntityHealth(ped, 0)
end)