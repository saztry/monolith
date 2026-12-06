-- Monolith Loader (own key server on Cloudflare + Linkvertise)
-- One-line loadstring for users:
-- loadstring(game:HttpGet("https://raw.githubusercontent.com/YOUR_NAME/YOUR_REPO/main/MonolithLoader.lua"))()

--------------------------------------------------------------------------------
-- SETTINGS
--------------------------------------------------------------------------------
local SETTINGS = {
	-- Your Cloudflare Worker address (no slash at the end)
	Server = "https://monolith-keys.leandrovier9.workers.dev",

	-- Where the key is remembered between runs
	KeyFile = "Monolith/key.txt"
}

--------------------------------------------------------------------------------
-- SERVICES & HELPERS
--------------------------------------------------------------------------------
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer

local function trim(s)
	return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"))
end

local function copyToClipboard(text)
	local fn = setclipboard or toclipboard or set_clipboard or (Clipboard and Clipboard.set)
	if type(fn) ~= "function" then
		return false
	end
	local ok = pcall(fn, text)
	return ok
end

-- Returns body, statusCode (statusCode may be nil when game:HttpGet succeeded)
local function httpGet(url)
	local ok, body = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(body) == "string" then
		return body, 200
	end
	local req = (syn and syn.request) or (http and http.request) or http_request or request or (fluxus and fluxus.request)
	if type(req) == "function" then
		local ok2, res = pcall(req, { Url = url, Method = "GET" })
		if ok2 and type(res) == "table" then
			return res.Body, res.StatusCode
		end
	end
	return nil, nil
end

local function saveKey(token)
	if type(writefile) ~= "function" then return end
	pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder("Monolith") then
			makefolder("Monolith")
		end
		writefile(SETTINGS.KeyFile, token)
	end)
end

local function loadSavedKey()
	if type(isfile) ~= "function" or type(readfile) ~= "function" then return nil end
	local ok, content = pcall(function()
		if isfile(SETTINGS.KeyFile) then
			return readfile(SETTINGS.KeyFile)
		end
		return nil
	end)
	if ok and type(content) == "string" and #trim(content) > 0 then
		return trim(content)
	end
	return nil
end

local function forgetKey()
	if type(delfile) == "function" then
		pcall(delfile, SETTINGS.KeyFile)
	elseif type(writefile) == "function" then
		pcall(writefile, SETTINGS.KeyFile, "")
	end
end

-- Accepts the key on its own, or with extra text around it
local function extractKey(input)
	input = string.upper(trim(input))
	local key = string.match(input, "MONO%-%w%w%w%w%w%-%w%w%w%w%w%-%w%w%w%w%w%-%w%w%w%w%w")
	return key or input
end

-- A stable ID for this device, so keys can't be shared between people
local cachedHwid = nil
local function getHwid()
	if cachedHwid then return cachedHwid end
	local raw = nil
	if type(gethwid) == "function" then
		local ok, v = pcall(gethwid)
		if ok and type(v) == "string" and v ~= "" then raw = v end
	end
	if not raw then
		local ok, v = pcall(function()
			return game:GetService("RbxAnalyticsService"):GetClientId()
		end)
		if ok and type(v) == "string" and v ~= "" then raw = v end
	end
	if not raw then
		raw = "uid-" .. tostring(LocalPlayer.UserId)
	end
	raw = string.gsub(raw, "[^%w%-{}:%.|_]", "")
	cachedHwid = string.sub(raw, 1, 128)
	return cachedHwid
end

local function getKeyLink()
	return SETTINGS.Server .. "/start?hwid=" .. HttpService:UrlEncode(getHwid())
end

local function nowMs()
	local ok, ms = pcall(function()
		return DateTime.now().UnixTimestampMillis
	end)
	return ok and ms or os.time() * 1000
end

local function describeTimeLeft(expiresAt)
	if not expiresAt then return "" end
	local mins = math.floor((expiresAt - nowMs()) / 60000)
	if mins >= 120 then
		return string.format(" • %dh left", math.floor(mins / 60))
	elseif mins >= 1 then
		return string.format(" • %dm left", mins)
	end
	return ""
end

local REASONS = {
	invalid = "That key doesn't exist. Press Get Key.",
	expired = "Key expired. Press Get Key for a new one.",
	device = "That key was made on a different device.",
	maintenance = "Script under maintenance. Please try again later.",
	blacklisted = "You have been blacklisted from Monolith."
}

-- Returns ok, messageOrInfo
local function checkKey(rawInput)
	local key = extractKey(rawInput)
	if key == "" then
		return false, "Enter a key first."
	end

	local query = "?key=" .. HttpService:UrlEncode(key) .. "&hwid=" .. HttpService:UrlEncode(getHwid())
		.. "&uid=" .. tostring(LocalPlayer.UserId)
	local body = httpGet(SETTINGS.Server .. "/api/verify" .. query)
	if not body then
		return false, "Couldn't reach the key server. Try again."
	end

	local okJson, data = pcall(function()
		return HttpService:JSONDecode(body)
	end)
	if not okJson or type(data) ~= "table" then
		return false, "Unexpected reply from the key server. Try again."
	end
	if data.valid ~= true then
		local reason = tostring(data.reason or "invalid")
		return false, (type(data.message) == "string" and data.message) or REASONS[reason] or REASONS.invalid, reason
	end

	local expiresAt = tonumber(data.expiresAt)
	if expiresAt and expiresAt <= 0 then expiresAt = nil end
	return true, { Token = key, ExpiresAt = expiresAt, Query = query, Role = data.role }
end

--------------------------------------------------------------------------------
-- UI (MONOLITH STYLE)
--------------------------------------------------------------------------------
local function getGuiParent()
	local ok, parent = pcall(function()
		if gethui then return gethui() end
		return CoreGui
	end)
	if ok and parent then return parent end
	return LocalPlayer:WaitForChild("PlayerGui")
end

local guiParent = getGuiParent()
for _, name in ipairs({ "MonolithKeyUI" }) do
	local old = guiParent:FindFirstChild(name)
	if old then old:Destroy() end
end

local Q_OUT = TweenInfo.new(0.24, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local Q_FAST = TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)

local function tween(obj, info, goals)
	local t = TweenService:Create(obj, info, goals)
	t:Play()
	return t
end

local function addCorner(parent, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 8)
	c.Parent = parent
	return c
end

local function addStroke(parent, color, thickness, trans)
	local s = Instance.new("UIStroke")
	s.Color = color or Color3.fromRGB(48, 48, 52)
	s.Thickness = thickness or 1
	s.Transparency = trans or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "MonolithKeyUI"
ScreenGui.ResetOnSpawn = false
ScreenGui.IgnoreGuiInset = true
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.DisplayOrder = 50
ScreenGui.Parent = guiParent

local Holder = Instance.new("Frame")
Holder.Size = UDim2.fromOffset(360, 240)
Holder.Position = UDim2.fromScale(0.5, 0.5)
Holder.AnchorPoint = Vector2.new(0.5, 0.5)
Holder.BackgroundTransparency = 1
Holder.Parent = ScreenGui

local HolderScale = Instance.new("UIScale")
HolderScale.Parent = Holder

local function fitScale()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
	return math.clamp(math.min((vp.X - 24) / 360, (vp.Y - 24) / 240), 0.6, 1)
end

local Window = Instance.new("Frame")
Window.Size = UDim2.fromScale(1, 1)
Window.BackgroundColor3 = Color3.fromRGB(18, 18, 20)
Window.BorderSizePixel = 0
Window.ClipsDescendants = true
Window.Parent = Holder
addCorner(Window, 10)
addStroke(Window, Color3.fromRGB(48, 48, 52), 1, 0.2)

pcall(function()
	local shadow = Instance.new("UIShadow")
	shadow.BlurRadius = UDim.new(0, 34)
	shadow.Color = Color3.fromRGB(0, 0, 0)
	shadow.Transparency = 0.35
	shadow.Offset = UDim2.fromOffset(0, 4)
	shadow.Parent = Window
end)

local WinGradient = Instance.new("UIGradient")
WinGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(28, 28, 30)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(18, 18, 20)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 12, 14))
})
WinGradient.Rotation = 65
WinGradient.Parent = Window

-- Top bar
local TopBar = Instance.new("Frame")
TopBar.Size = UDim2.new(1, 0, 0, 38)
TopBar.BackgroundTransparency = 1
TopBar.Parent = Window

local Divider = Instance.new("Frame")
Divider.Size = UDim2.new(1, -24, 0, 1)
Divider.Position = UDim2.new(0.5, 0, 1, 0)
Divider.AnchorPoint = Vector2.new(0.5, 1)
Divider.BackgroundColor3 = Color3.fromRGB(45, 45, 50)
Divider.BackgroundTransparency = 0.35
Divider.BorderSizePixel = 0
Divider.Parent = TopBar

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 150, 1, 0)
Title.Position = UDim2.fromOffset(16, 0)
Title.BackgroundTransparency = 1
Title.Text = "M O N O L I T H"
Title.Font = Enum.Font.GothamBold
Title.TextSize = 12
Title.TextColor3 = Color3.fromRGB(255, 255, 255)
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local Shimmer = Instance.new("UIGradient")
Shimmer.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(115, 115, 122)),
	ColorSequenceKeypoint.new(0.35, Color3.fromRGB(155, 155, 162)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 255, 255)),
	ColorSequenceKeypoint.new(0.65, Color3.fromRGB(155, 155, 162)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(115, 115, 122))
})
Shimmer.Rotation = 18
Shimmer.Parent = Title

local SubTitle = Instance.new("TextLabel")
SubTitle.Size = UDim2.new(0, 110, 1, 0)
SubTitle.Position = UDim2.fromOffset(118, 0)
SubTitle.BackgroundTransparency = 1
SubTitle.Text = "KEY SYSTEM"
SubTitle.Font = Enum.Font.GothamMedium
SubTitle.TextSize = 9
SubTitle.TextColor3 = Color3.fromRGB(105, 105, 112)
SubTitle.TextXAlignment = Enum.TextXAlignment.Left
SubTitle.Parent = TopBar

local CloseBtn = Instance.new("TextButton")
CloseBtn.Size = UDim2.fromOffset(22, 22)
CloseBtn.Position = UDim2.new(1, -14, 0.5, 0)
CloseBtn.AnchorPoint = Vector2.new(1, 0.5)
CloseBtn.BackgroundColor3 = Color3.fromRGB(28, 28, 32)
CloseBtn.Text = "✕"
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 10
CloseBtn.TextColor3 = Color3.fromRGB(170, 170, 175)
CloseBtn.AutoButtonColor = false
CloseBtn.Parent = TopBar
addCorner(CloseBtn, 6)
addStroke(CloseBtn, Color3.fromRGB(52, 52, 58), 1)

-- Key input
local KeyLabel = Instance.new("TextLabel")
KeyLabel.Size = UDim2.new(1, -32, 0, 14)
KeyLabel.Position = UDim2.fromOffset(16, 48)
KeyLabel.BackgroundTransparency = 1
KeyLabel.Text = "Enter your key"
KeyLabel.Font = Enum.Font.GothamMedium
KeyLabel.TextSize = 10
KeyLabel.TextColor3 = Color3.fromRGB(150, 150, 158)
KeyLabel.TextXAlignment = Enum.TextXAlignment.Left
KeyLabel.Parent = Window

local KeyBox = Instance.new("TextBox")
KeyBox.Size = UDim2.new(1, -32, 0, 32)
KeyBox.Position = UDim2.fromOffset(16, 66)
KeyBox.BackgroundColor3 = Color3.fromRGB(26, 26, 29)
KeyBox.BorderSizePixel = 0
KeyBox.ClearTextOnFocus = false
KeyBox.Text = ""
KeyBox.PlaceholderText = "Paste your key here..."
KeyBox.PlaceholderColor3 = Color3.fromRGB(95, 95, 102)
KeyBox.Font = Enum.Font.GothamMedium
KeyBox.TextSize = 11
KeyBox.TextColor3 = Color3.fromRGB(245, 245, 250)
KeyBox.TextXAlignment = Enum.TextXAlignment.Left
KeyBox.TextTruncate = Enum.TextTruncate.AtEnd
KeyBox.Parent = Window
addCorner(KeyBox, 7)
local KeyStroke = addStroke(KeyBox, Color3.fromRGB(52, 52, 58), 1)
local KeyPad = Instance.new("UIPadding")
KeyPad.PaddingLeft = UDim.new(0, 10)
KeyPad.PaddingRight = UDim.new(0, 10)
KeyPad.Parent = KeyBox

KeyBox.Focused:Connect(function()
	tween(KeyStroke, Q_FAST, { Color = Color3.fromRGB(220, 220, 228) })
end)
KeyBox.FocusLost:Connect(function()
	tween(KeyStroke, Q_FAST, { Color = Color3.fromRGB(52, 52, 58) })
end)

-- Buttons
local function makeButton(text, primary, position, size)
	local idleBg = primary and Color3.fromRGB(225, 225, 230) or Color3.fromRGB(26, 26, 29)
	local hoverBg = primary and Color3.fromRGB(245, 245, 250) or Color3.fromRGB(34, 34, 38)

	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = idleBg
	b.Text = text
	b.Font = Enum.Font.GothamBold
	b.TextSize = 11
	b.TextColor3 = primary and Color3.fromRGB(16, 16, 18) or Color3.fromRGB(235, 235, 240)
	b.AutoButtonColor = false
	b.Parent = Window
	addCorner(b, 7)
	addStroke(b, primary and Color3.fromRGB(245, 245, 250) or Color3.fromRGB(52, 52, 58), 1, primary and 0.4 or 0)
	local sc = Instance.new("UIScale")
	sc.Parent = b

	b.MouseEnter:Connect(function() tween(b, Q_FAST, { BackgroundColor3 = hoverBg }) end)
	b.MouseLeave:Connect(function()
		tween(b, Q_FAST, { BackgroundColor3 = idleBg })
		tween(sc, Q_FAST, { Scale = 1 })
	end)
	b.MouseButton1Down:Connect(function()
		tween(sc, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 0.96 })
	end)
	b.MouseButton1Up:Connect(function()
		tween(sc, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	end)
	return b
end

local GetKeyBtn = makeButton("GET KEY", false, UDim2.fromOffset(16, 108), UDim2.new(0.5, -21, 0, 32))
local VerifyBtn = makeButton("VERIFY KEY", true, UDim2.new(0.5, 5, 0, 108), UDim2.new(0.5, -21, 0, 32))

-- Link row (shown after Get Key, can be copied again)
local LinkBox = Instance.new("TextBox")
LinkBox.Size = UDim2.new(1, -98, 0, 28)
LinkBox.Position = UDim2.fromOffset(16, 152)
LinkBox.BackgroundColor3 = Color3.fromRGB(22, 22, 25)
LinkBox.BorderSizePixel = 0
LinkBox.ClearTextOnFocus = false
LinkBox.TextEditable = false
LinkBox.Text = ""
LinkBox.PlaceholderText = "Press Get Key to receive your link"
LinkBox.PlaceholderColor3 = Color3.fromRGB(85, 85, 92)
LinkBox.Font = Enum.Font.Gotham
LinkBox.TextSize = 10
LinkBox.TextColor3 = Color3.fromRGB(200, 200, 208)
LinkBox.TextXAlignment = Enum.TextXAlignment.Left
LinkBox.TextTruncate = Enum.TextTruncate.AtEnd
LinkBox.Parent = Window
addCorner(LinkBox, 6)
addStroke(LinkBox, Color3.fromRGB(44, 44, 50), 1)
local LinkPad = Instance.new("UIPadding")
LinkPad.PaddingLeft = UDim.new(0, 9)
LinkPad.PaddingRight = UDim.new(0, 9)
LinkPad.Parent = LinkBox

local CopyBtn = makeButton("COPY", false, UDim2.new(1, -76, 0, 152), UDim2.fromOffset(60, 28))

-- Terms line: players are told up front that access can be removed
local TermsLabel = Instance.new("TextLabel")
TermsLabel.Size = UDim2.new(1, -32, 0, 12)
TermsLabel.Position = UDim2.fromOffset(16, 186)
TermsLabel.BackgroundTransparency = 1
TermsLabel.Text = "By using Monolith you agree the owner may kick or block you."
TermsLabel.Font = Enum.Font.Gotham
TermsLabel.TextSize = 9
TermsLabel.TextColor3 = Color3.fromRGB(100, 100, 108)
TermsLabel.TextXAlignment = Enum.TextXAlignment.Left
TermsLabel.TextTruncate = Enum.TextTruncate.AtEnd
TermsLabel.Parent = Window

-- Status line
local StatusDot = Instance.new("Frame")
StatusDot.Size = UDim2.fromOffset(6, 6)
StatusDot.Position = UDim2.new(0, 19, 1, -26)
StatusDot.AnchorPoint = Vector2.new(0.5, 0.5)
StatusDot.BackgroundColor3 = Color3.fromRGB(120, 120, 128)
StatusDot.BorderSizePixel = 0
StatusDot.Parent = Window
addCorner(StatusDot, 99)

local StatusLabel = Instance.new("TextLabel")
StatusLabel.Size = UDim2.new(1, -46, 0, 16)
StatusLabel.Position = UDim2.new(0, 30, 1, -34)
StatusLabel.BackgroundTransparency = 1
StatusLabel.Text = "Complete 2 short steps to get a key."
StatusLabel.Font = Enum.Font.Gotham
StatusLabel.TextSize = 10
StatusLabel.TextColor3 = Color3.fromRGB(150, 150, 158)
StatusLabel.TextXAlignment = Enum.TextXAlignment.Left
StatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
StatusLabel.Parent = Window

local STATUS_COLORS = {
	info = Color3.fromRGB(150, 150, 158),
	busy = Color3.fromRGB(210, 210, 218),
	ok = Color3.fromRGB(245, 245, 250),
	err = Color3.fromRGB(255, 120, 120)
}

local function setStatus(text, kind)
	local color = STATUS_COLORS[kind or "info"] or STATUS_COLORS.info
	StatusLabel.Text = text
	tween(StatusLabel, Q_FAST, { TextColor3 = color })
	StatusDot.Size = UDim2.fromOffset(10, 10)
	StatusDot.BackgroundColor3 = color
	tween(StatusDot, TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(6, 6) })
end

--------------------------------------------------------------------------------
-- DRAG, OPEN / CLOSE, SHIMMER
--------------------------------------------------------------------------------
local connections = {}
local dragging, dragStart, startPos, dragInput = false, nil, nil, nil

table.insert(connections, TopBar.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startPos = Holder.Position
		input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End then dragging = false end
		end)
	end
end))
table.insert(connections, TopBar.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		dragInput = input
	end
end))
table.insert(connections, UserInputService.InputChanged:Connect(function(input)
	if dragging and input == dragInput then
		local d = input.Position - dragStart
		tween(Holder, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		})
	end
end))

local shimmerPhase = 0
table.insert(connections, RunService.RenderStepped:Connect(function(dt)
	shimmerPhase = (shimmerPhase + dt * 0.65) % 2.4
	Shimmer.Offset = Vector2.new(shimmerPhase - 1.2, 0)
end))

local function closeUI(callback)
	local base = HolderScale.Scale
	tween(HolderScale, TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.In), { Scale = base * 0.88 })
	local t = tween(Window, TweenInfo.new(0.22), { BackgroundTransparency = 1 })
	t.Completed:Connect(function()
		for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
		ScreenGui:Destroy()
		if callback then callback() end
	end)
end

HolderScale.Scale = fitScale() * 0.88
tween(HolderScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = fitScale() })

CloseBtn.MouseButton1Click:Connect(function()
	closeUI()
end)

--------------------------------------------------------------------------------
-- ACTIONS
--------------------------------------------------------------------------------
local busy = false

-- Downloads and compiles Monolith while the key window is still open, so any problem shows in the status line
local function prepareMonolith(info)
	local scriptUrl = SETTINGS.Server .. "/api/script" .. info.Query
	local src = httpGet(scriptUrl)
	if type(src) ~= "string" or #src == 0 then
		return nil, "Couldn't download Monolith. Try again."
	end
	local head = string.lower(string.sub(src, 1, 300))
	if string.find(head, "<!doctype", 1, true) or string.find(head, "<html", 1, true) then
		warn("[Monolith Loader] Key server returned a web page, not a script.")
		return nil, "Script link returns a web page, not Lua. Tell the owner."
	end
	local fn, err = loadstring(src)
	if not fn then
		warn("[Monolith Loader] Monolith failed to compile: " .. tostring(err))
		return nil, "Monolith failed to load. Tell the owner."
	end
	return fn
end

local function onVerified(info)
	saveKey(info.Token)
	setStatus("Key accepted" .. describeTimeLeft(info.ExpiresAt) .. " • loading Monolith...", "ok")
	local fn, err = prepareMonolith(info)
	if not fn then
		setStatus(err, "err")
		return
	end
	-- Monolith reads this to join the player network
	if type(getgenv) == "function" then
		pcall(function()
			getgenv().MonolithAuth = { Server = SETTINGS.Server, Key = info.Token, Hwid = getHwid(), Role = info.Role }
		end)
	end
	task.delay(0.5, function()
		closeUI(function()
			task.spawn(function()
				local ok, runErr = pcall(fn)
				if not ok then
					warn("[Monolith Loader] Monolith error: " .. tostring(runErr))
				end
			end)
		end)
	end)
end

local function verify(input, isSaved)
	if busy then return end
	busy = true
	setStatus(isSaved and "Checking your saved key..." or "Checking key...", "busy")
	local ok, result, reason = checkKey(input)
	if ok then
		onVerified(result)
		busy = false
	else
		busy = false
		if reason == "maintenance" or reason == "blacklisted" then
			-- keep the saved key: maintenance ends, and a blacklist can be lifted
			setStatus(result, "err")
		elseif isSaved then
			forgetKey()
			KeyBox.Text = ""
			setStatus("Saved key expired. Press Get Key for a new one.", "info")
		else
			setStatus(result, "err")
		end
	end
end

GetKeyBtn.MouseButton1Click:Connect(function()
	local link = getKeyLink()
	LinkBox.Text = link
	if copyToClipboard(link) then
		setStatus("Link copied to your clipboard. Open it in your browser.", "ok")
	else
		setStatus("Copy the link below and open it in your browser.", "info")
	end
end)

CopyBtn.MouseButton1Click:Connect(function()
	if LinkBox.Text == "" then
		LinkBox.Text = getKeyLink()
	end
	if copyToClipboard(LinkBox.Text) then
		setStatus("Link copied again.", "ok")
	else
		setStatus("Your executor can't copy. Select the link and copy it.", "err")
	end
end)

VerifyBtn.MouseButton1Click:Connect(function()
	task.spawn(verify, KeyBox.Text, false)
end)

KeyBox.FocusLost:Connect(function(enterPressed)
	if enterPressed and trim(KeyBox.Text) ~= "" then
		task.spawn(verify, KeyBox.Text, false)
	end
end)

-- Returning user: try the remembered key first
local saved = loadSavedKey()
if saved then
	KeyBox.Text = saved
	task.spawn(verify, saved, true)
end
