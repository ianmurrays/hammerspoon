-- Hammerspoon Configuration

local slackStatus = require("slack_status")
local scratchpad = require("scratchpad")
local batteryIndicator = require("battery_indicator")
local hyperduck = require("hyperduck")
local windowManager = require("window_manager")
local windowLayouts = require("window_layouts")
local gifFinder = require("gif_finder")
local screenBlur = require("screen_blur")
local stt = require("stt")
local sttReview = require("stt_review")
local clipboardHistory = require("clipboard_history")
local mouseGrid = require("mouse_grid")
local unifiedMenu = require("unified_menu")
local ejectLock = require("eject_lock")
local whatcable = require("whatcable")
local keyboardLock = require("keyboard_lock")
local stallLog = require("stall_log")
local voiceMode = require("voice_mode")
local notify = require("notify")
local ntfy = require("ntfy")
local pilot = require("pilot")

-- Read Slack token from macOS Keychain
-- One-time setup: security add-generic-password -a "$USER" -s "slack-status-token" -w "xoxp-your-token-here"
local function getKeychainPassword(service, account)
	local output, status = hs.execute(
		string.format('/usr/bin/security find-generic-password -s "%s" -a "%s" -w 2>/dev/null', service, account)
	)
	if status and output then
		return output:gsub("%s+$", "") -- trim trailing whitespace
	end
	return nil
end

local slackToken = getKeychainPassword("slack-status-token", os.getenv("USER"))

if not slackToken then
	hs.alert.show(
		'Slack token not found in Keychain! Add it with:\nsecurity add-generic-password -a "$USER" -s "slack-status-token" -w "your-token"'
	)
end

slackStatus.init({
	token = slackToken,

	-- WiFi network to status mapping
	statusMap = {
		["M-Net"] = {
			text = "Working from home",
			emoji = ":house:",
			menuEmoji = "🏠",
		},
		["POP2"] = {
			text = "In the office",
			emoji = ":office:",
			menuEmoji = "🏢",
		},
		["Serpens"] = {
			text = "On the go",
			emoji = ":iphone:",
			menuEmoji = "📱",
		},
	},

	-- Manual status options (shown in menu bar)
	manualStatuses = {
		{
			name = "🏠 Working from home",
			text = "Working from home",
			emoji = ":house:",
			useEndOfDay = true,
		},
		{
			name = "🏢 In the office",
			text = "In the office",
			emoji = ":office:",
			useEndOfDay = true,
		},
		{
			name = "📱 On the go",
			text = "On the go",
			emoji = ":iphone:",
			useEndOfDay = true,
		},
		{
			name = "🤒 Sick",
			text = "Sick",
			emoji = ":face_with_thermometer:",
			useEndOfDay = true,
		},
		{
			name = "👨 Sick child",
			text = "Sick child",
			emoji = ":child:",
			useEndOfDay = true,
		},
	},

	-- Default status when not on a recognized network
	defaultStatus = {
		text = "",
		emoji = "",
		expiration = 0,
	},

	-- Set to true to NOT clear your status when WiFi is not detected or on unknown networks
	-- Set to false to clear status on unknown networks
	preserveStatusOnUnknown = true,

	-- Resilience configuration
	wifiChangeDelay = 3, -- Seconds to wait after WiFi change before updating
	maxRetries = 3, -- Maximum number of retry attempts for failed HTTP requests
	retryBaseDelay = 2, -- Base delay in seconds for exponential backoff (2s, 4s, 8s)

	-- Auto-refresh configuration (status expires after this interval, then gets refreshed)
	refreshInterval = 5 * 60 - 10, -- 5 minutes - 10 seconds in seconds, so we refresh before the status expires
})

-- Initialize Scratchpad (Ctrl+Option+S to toggle)
scratchpad.init({})

-- Initialize Battery Indicator
batteryIndicator.init({})

-- Initialize Hyperduck URL opener
hyperduck.init({})

-- Initialize Window Manager (Rectangle-style shortcuts)
windowManager.init({})

-- Initialize Window Layouts (saved window positions per display set, from the unified menu)
windowLayouts.init({})

-- Initialize GIF Finder (Ctrl+Option+G to toggle)
-- One-time setup: security add-generic-password -a "$USER" -s "klipy-api-key" -w "YOUR_API_KEY"
local klipyApiKey = getKeychainPassword("klipy-api-key", os.getenv("USER"))
gifFinder.init({
	apiKey = klipyApiKey,
})

-- Initialize Screen Blur (Ctrl+Alt+B to toggle)
screenBlur.init({})

-- Initialize STT (fn+Space toggle, fn+Shift hold-to-talk)
-- The transcript polish uses Claude Sonnet when this key exists, else Mistral (mistral-api-key).
-- One-time setup (asks for the key): security add-generic-password -a "$USER" -s "anthropic-api-key" -w
local anthropicApiKey = getKeychainPassword("anthropic-api-key", os.getenv("USER"))
stt.init({
	llm_api_key = anthropicApiKey or getKeychainPassword("mistral-api-key", os.getenv("USER")),
	llm_api_url = anthropicApiKey and "https://api.anthropic.com/v1/messages",
	llm_model = anthropicApiKey and "claude-sonnet-5-5",
	backend = "apple",
	locales = { "en-US", "es-CL" },
	-- While Pilot or voice mode is on, recordings go there instead of the frontmost app
	on_record_start = function()
		return pilot.claimRecording() or voiceMode.claimRecording()
	end,
})

-- Initialize STT Review (weekly AI check of the dictation history; hammerspoon://stt-review runs it now)
sttReview.init()

-- Initialize Voice Mode (Claude Code talks back; driven by ~/.claude/skills/voice-mode)
voiceMode.init({ stt = stt })

-- Initialize Pilot (Ctrl+Alt+P: control the Mac by voice; uses the anthropic-api-key from above)
pilot.init({ stt = stt, voice_mode = voiceMode, api_key = anthropicApiKey })

-- Initialize Notify (sticky notifications from Claude Code: hammerspoon://notify)
notify.init()

-- Initialize ntfy (macOS notifications from ntfy.sh topics; topics live in the Keychain, off when missing)
-- One-time setup: security add-generic-password -a "$USER" -s "ntfy-topics" -w "topic-a,topic-b"
ntfy.init({ topics = getKeychainPassword("ntfy-topics", os.getenv("USER")) })

-- Initialize Clipboard History (Ctrl+Alt+V to show)
clipboardHistory.init({})

-- Initialize Eject Lock (Eject key locks the screen)
ejectLock.init({})

-- Initialize WhatCable menubar (USB-C/Thunderbolt cable data)
whatcable.init({})

-- Initialize Keyboard Lock (Ctrl+Alt+K locks the keyboard for a clean)
keyboardLock.init({})

-- -- Initialize Mouse Grid (tap left Cmd to toggle keyboard-driven mouse)
-- mouseGrid.init({})

-- Initialize Unified Menu (combines Slack Status, Hyperduck, Scratchpad, Screen Blur, Clipboard History,
-- Keyboard Lock)
unifiedMenu.init({
	slackStatus = slackStatus,
	hyperduck = hyperduck,
	scratchpad = scratchpad,
	screenBlur = screenBlur,
	clipboardHistory = clipboardHistory,
	keyboardLock = keyboardLock,
	windowLayouts = windowLayouts,
})

-- URL actions for launchers (e.g. Tinycast custom command: open -g hammerspoon://scratchpad)
for name, fn in pairs({
	scratchpad = scratchpad.toggle,
	gif = gifFinder.toggle,
	clipboard = clipboardHistory.toggle,
	blur = screenBlur.toggle,
	stt = stt.toggle,
	["stt-history"] = stt.showHistory,
	["stt-settings"] = stt.toggleSettings,
	["stt-review"] = sttReview.run,
	["pilot-review"] = pilot.review,
	["keyboard-lock"] = keyboardLock.lock,
}) do
	hs.urlevent.bind(name, function()
		fn()
	end)
end

-- Initialize Stall Log (writes keyboard delay data to ~/Library/Logs/hammerspoon-stall.log).
-- Initialize it last, because the config load itself blocks the main thread.
stallLog.init({})
