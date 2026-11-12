-- ntfy.sh subscriber: one curl stream for all topics, each message becomes a macOS notification.
-- Topics come from the Keychain (see init.lua), never from this repo: on ntfy.sh a topic name is the password.

local M = {}

local task, watchdog, stopped, url, since, lastSeen, buf

local function onMessage(msg)
	local click = msg.click
	hs.notify
		.new(click and function()
			hs.urlevent.openURL(click)
		end or nil, {
			title = msg.title or msg.topic,
			subTitle = msg.title and msg.topic or nil,
			informativeText = msg.message,
			soundName = msg.priority == 5 and hs.notify.defaultNotificationSound or nil,
			withdrawAfter = 0,
		})
		:send()
end

local start

local function onOutput(_, out)
	lastSeen = os.time()
	buf = buf .. (out or "")
	for line in buf:gmatch("([^\n]*)\n") do
		local ok, msg = pcall(hs.json.decode, line)
		if ok and type(msg) == "table" and msg.event == "message" then
			since = msg.id
			onMessage(msg)
		end
	end
	buf = buf:match("[^\n]*$")
	return true
end

start = function()
	if stopped then
		return
	end
	buf, lastSeen = "", os.time()
	task = hs.task.new("/usr/bin/curl", function()
		hs.timer.doAfter(5, start)
	end, onOutput, { "-sN", url .. "?since=" .. since })
	task:start()
end

function M.init(cfg)
	local topics = {}
	for t in (cfg.topics or ""):gmatch("[%w_-]+") do
		topics[#topics + 1] = t
	end
	if #topics == 0 then
		return M
	end
	url = (cfg.server or "https://ntfy.sh") .. "/" .. table.concat(topics, ",") .. "/json"
	since, stopped = tostring(os.time()), false -- only messages from now on
	start()
	-- ntfy sends a keepalive every 45 s. Silence past 120 s means a dead connection (after sleep, say): restart it.
	watchdog = hs.timer.doEvery(60, function()
		if task and os.time() - lastSeen > 120 then
			task:terminate()
		end
	end)
	-- ponytail: no auth token support, add an Authorization header when a protected topic shows up
	return M
end

function M.stop()
	stopped = true
	if watchdog then
		watchdog:stop()
	end
	if task then
		task:terminate()
	end
end

return M
