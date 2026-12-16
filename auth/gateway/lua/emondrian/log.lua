-- Error-log messages without the request line. ngx.log inside a request appends it (so does
-- ngx.errlog's raw_log), and on /xmla?emondrian_token=… that line holds a personal token
-- (link.lua). A zero-delay timer runs outside the request, so its message goes alone.

local M = {}

function M.out_of_request(level, message)
  -- Without a timer (the worker is shutting down) the message is dropped rather than written
  -- with the request line
  ngx.timer.at(0, function() ngx.log(level, message) end)
end

-- ngx.log's form (level, then any number of values), written without the request line. Every
-- message of the gateway's own code goes through here: a direct ngx.log on /xmla?emondrian_token=…
-- wrote the token into the error log (and wherever that log is shipped).
function M.write(level, ...)
  local parts = {}
  for i = 1, select("#", ...) do
    parts[i] = tostring((select(i, ...)))
  end
  local message = table.concat(parts)
  local phase = ngx.get_phase()
  if phase == "init" or phase == "init_worker" or phase == "timer" then
    -- No request here, hence no request line; init cannot start timers
    ngx.log(level, message)
  else
    M.out_of_request(level, message)
  end
end

return M
