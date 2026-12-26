-- Diagnostics only. Consume the exact built-in success marker inside MPV;
-- do not forward any raw log messages, titles, URLs or provider data.
local mp = require 'mp'
local entry = nil
local sent = false

mp.register_event('start-file', function(event)
    entry = event.playlist_entry_id
    sent = false
end)
mp.register_event('end-file', function()
    entry = nil
    sent = false
end)
mp.register_event('file-loaded', function()
    entry = nil
end)
mp.register_event('log-message', function(event)
    if entry == nil or sent or event.prefix ~= 'ytdl_hook' or event.level ~= 'v' then return end
    if event.text ~= 'youtube-dl succeeded!\n' and event.text ~= 'youtube-dl succeeded!' then return end
    sent = true
    mp.commandv('script-message', 'veyr-resolver-ready', tostring(entry))
end)
mp.enable_messages('v')
