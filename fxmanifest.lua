fx_version 'cerulean'
lua54 'yes'
game 'gta5'

shared_script "functions.lua"

server_scripts {
    "@oxmysql/lib/MySQL.lua",
    "@es_extended/imports.lua",
    "config.lua",
    "server.lua"
}

client_script "client.lua"