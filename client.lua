RegisterNetEvent("velora:heal-player", function()
    local ped = PlayerPedId();
    local health = GetEntityHealth(ped)
    local maxHealth = GetEntityMaxHealth(ped)

    if health < maxHealth then
        SetEntityHealth(ped, maxHealth)
    end
    print(maxHealth)
end)