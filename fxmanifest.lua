fx_version 'cerulean'
game 'gta5'

lua54 'yes'

description 'Custom organ harvesting for Qbox with ox_target and ox_inventory'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/utils.lua',
}

client_scripts {
    'client/utils.lua',
    'client/main.lua',
}

server_scripts {
    'server/utils.lua',
    'server/main.lua',
}

dependencies {
    'ox_lib',
    'ox_target',
    'ox_inventory',
    'qbx_core',
}
