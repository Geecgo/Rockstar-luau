--[[ ROCKSTAR | Explorer + Properties (read-only), all in one script. ]]
--[[ Paste the whole thing into Studio's command bar and press Enter. Pasting it again restarts it. ]]
--[[ It also works as a LocalScript in StarterPlayerScripts if you want it inside the running game. ]]
--[[ Drag the header to move it, X closes it, RightShift shows/hides it. ]]
--[[ To remove it completely, run:  _G.CloseRockstar() ]]

local TOGGLE_KEY = Enum.KeyCode.RightShift
local OWNER_ONLY = true --[[ false = every player in your game gets the window ]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local REMOTE_NAME = "RockstarExplorerRemote"
local COMMAND_BAR = script == nil --[[ only the command bar has no script object ]]
local EDITING = not RunService:IsRunning()
local SEES_SERVER = COMMAND_BAR and (EDITING or RunService:IsServer())

local function isOwner(player)
	if RunService:IsStudio() then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User then
		return player.UserId == game.CreatorId
	end
	local ok, rank = pcall(function()
		return player:GetRankInGroup(game.CreatorId)
	end)
	return ok and rank == 255
end

--[[ reading properties ]]

local FALLBACK = {
	"Name", "Parent", "Archivable", "Position", "Size", "Orientation", "Color", "Material",
	"Transparency", "Anchored", "CanCollide", "Value", "Enabled", "Text", "Visible",
}

local classProps = {}

--[[ Asks Roblox which properties a class has: { {category, name}, ... } ]]
local function propsOf(className)
	local cached = classProps[className]
	if cached then
		return cached
	end
	local out = {}
	local ok, list = pcall(function()
		return game:GetService("ReflectionService"):GetPropertiesOfClass(className)
	end)
	if ok and list and #list > 0 then
		for _, p in list do
			local display = p.Display
			local old = display and display.DeprecationMessage
			local usable = p.Name ~= "Source" and p.Name ~= "ClassName" and string.match(p.Name, "^%u")
			if usable and not old then
				table.insert(out, { category = display and display.Category or "Data", name = p.Name })
			end
		end
	else
		for _, name in FALLBACK do
			table.insert(out, { category = "Data", name = name })
		end
	end
	table.sort(out, function(a, b)
		if a.category ~= b.category then
			return a.category < b.category
		end
		return a.name < b.name
	end)
	classProps[className] = out
	return out
end

local function num(n)
	if n ~= n or math.abs(n) == math.huge then
		return tostring(n)
	end
	local s = string.format("%.3f", n)
	s = string.gsub(s, "0+$", "")
	s = string.gsub(s, "%.$", "")
	return if s == "-0" then "0" else s
end

--[[ Value -> text, plus a colour when there is one to show. ]]
local function show(v)
	local t = typeof(v)
	if v == nil then
		return "", nil
	elseif t == "number" then
		return num(v), nil
	elseif t == "string" then
		return (string.gsub(string.sub(v, 1, 200), "%s+", " ")), nil
	elseif t == "Instance" then
		return v.Name, nil
	elseif t == "EnumItem" then
		return v.Name, nil
	elseif t == "Vector3" then
		return num(v.X) .. ", " .. num(v.Y) .. ", " .. num(v.Z), nil
	elseif t == "Vector2" then
		return num(v.X) .. ", " .. num(v.Y), nil
	elseif t == "CFrame" then
		return num(v.X) .. ", " .. num(v.Y) .. ", " .. num(v.Z), nil
	elseif t == "Color3" then
		return string.format("%d, %d, %d", math.round(v.R * 255), math.round(v.G * 255), math.round(v.B * 255)), v
	elseif t == "BrickColor" then
		return v.Name, v.Color
	end
	return string.sub(tostring(v), 1, 200), nil
end

local function read(inst, name)
	return pcall(function()
		return inst[name]
	end)
end

--[[ Every readable row for one instance: { {category, name, get}, ... } ]]
local function rowsFor(inst)
	local rows = {
		{ category = " Instance", name = "ClassName", get = function() return inst.ClassName end },
		{ category = " Instance", name = "Path", get = function() return inst:GetFullName() end },
	}
	for _, p in propsOf(inst.ClassName) do
		if read(inst, p.name) then
			table.insert(rows, {
				category = p.category,
				name = p.name,
				get = function()
					local ok, v = read(inst, p.name)
					return if ok then v else nil
				end,
			})
		end
	end
	local names = {}
	for name in inst:GetAttributes() do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		table.insert(rows, { category = "Attributes", name = name, get = function() return inst:GetAttribute(name) end })
	end
	local tags = CollectionService:GetTags(inst)
	if #tags > 0 then
		table.insert(rows, { category = "Tags", name = "Tags", get = function() return table.concat(tags, ", ") end })
	end
	return rows
end

--[[ server half ]]

if not COMMAND_BAR and RunService:IsServer() then
	local ROOTS = { game:GetService("ServerScriptService"), game:GetService("ServerStorage") }
	local idOf, instOf, nextId = {}, {}, 0

	local function describe(inst)
		local id = idOf[inst]
		if not id then
			nextId += 1
			id = "s" .. nextId
			idOf[inst], instOf[id] = id, inst
			inst.Destroying:Once(function()
				idOf[inst], instOf[id] = nil, nil
			end)
		end
		return { id = id, name = inst.Name, class = inst.ClassName, kids = #inst:GetChildren() > 0 }
	end

	local function inScope(inst)
		for _, root in ROOTS do
			if inst == root or inst:IsDescendantOf(root) then
				return true
			end
		end
		return false
	end

	local allowed = {}
	Players.PlayerRemoving:Connect(function(player)
		allowed[player] = nil
	end)

	local remote = Instance.new("RemoteFunction")
	remote.Name = REMOTE_NAME
	remote.OnServerInvoke = function(player, action, id)
		if allowed[player] == nil then
			allowed[player] = isOwner(player)
		end
		if not allowed[player] then
			return nil
		end
		if action == "roots" then
			local out = {}
			for _, root in ROOTS do
				out[root.Name] = describe(root)
			end
			return out
		end
		local inst = if type(id) == "string" then instOf[id] else nil
		if not inst or not inScope(inst) then
			return nil
		end
		local out = {}
		if action == "children" then
			for _, child in inst:GetChildren() do
				table.insert(out, describe(child))
			end
		elseif action == "props" then
			for _, row in rowsFor(inst) do
				local text, color = show(row.get())
				table.insert(out, { category = row.category, name = row.name, text = text, color = color })
			end
		end
		return out
	end
	remote.Parent = ReplicatedStorage
	return
end

--[[ client half ]]

local player = Players.LocalPlayer
if not COMMAND_BAR and OWNER_ONLY and not isOwner(player) then
	return
end

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local WIDTH, HEADER, ROW = 340, 46, 24
local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
local HEIGHT = math.clamp(math.floor(viewport.Y - 90), 360, 680)

local SEARCH_Y = HEADER + 10
local TREE_Y = SEARCH_Y + 40
local TREE_H = math.floor((HEIGHT - TREE_Y - 34 - 10) * 0.58)
local PROP_BAR_Y = TREE_Y + TREE_H
local PROP_Y = PROP_BAR_Y + 34
local PROP_H = HEIGHT - PROP_Y - 10

local rgb = Color3.fromRGB
local PANEL, HEAD, WHITE = rgb(16, 21, 30), rgb(12, 17, 24), Color3.new(1, 1, 1)
local TITLE, TEXT, MUTED = rgb(230, 238, 248), rgb(205, 213, 224), rgb(139, 139, 149)
local BLUE, BLUE_HI, FROST = rgb(90, 156, 255), rgb(156, 198, 255), rgb(143, 180, 216)
local AMBER, RED, SNOW = rgb(242, 196, 106), rgb(208, 69, 58), rgb(224, 240, 255)

local FAMILY = "rbxasset://fonts/families/BuilderSans.json"
local REGULAR = Font.new(FAMILY, Enum.FontWeight.Regular)
local SEMIBOLD = Font.new(FAMILY, Enum.FontWeight.SemiBold)
local BOLD = Font.new(FAMILY, Enum.FontWeight.Bold)
local FULL = UDim.new(1, 0)

local function box(parent, x, y, w, h, color, z, class)
	local f = Instance.new(class or "Frame")
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(w, h)
	f.BorderSizePixel = 0
	f.BackgroundTransparency = if color then 0 else 1
	f.BackgroundColor3 = color or WHITE
	f.ZIndex = z
	f.Parent = parent
	return f
end

local function round(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

local function outline(parent, color, transparency)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color
	s.Transparency = transparency
	s.Thickness = 1
	s.Parent = parent
	return s
end

local function label(parent, text, font, size, color, x, y, w, h, z)
	local t = box(parent, x, y, w, h, nil, z or 5, "TextLabel")
	t.FontFace = font
	t.Text = text
	t.TextSize = size
	t.TextColor3 = color
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.TextTruncate = Enum.TextTruncate.AtEnd
	return t
end

local function line(icon, s, x1, y1, x2, y2, width, color)
	local dx, dy = (x2 - x1) * s, (y2 - y1) * s
	local thick = width * s
	local f = box(icon, 0, 0, math.sqrt(dx * dx + dy * dy) + thick, thick, color, 6)
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset((x1 + x2) / 2 * s, (y1 + y2) / 2 * s)
	f.Rotation = math.deg(math.atan2(dy, dx))
	round(f, FULL)
	return f
end

--[[ window ]]

if COMMAND_BAR and EDITING then --[[ earlier version left this behind when run from the command bar ]]
	local leftover = ReplicatedStorage:FindFirstChild(REMOTE_NAME)
	if leftover then
		leftover:Destroy()
	end
end

local guiParent = if COMMAND_BAR then game:GetService("CoreGui") else player:WaitForChild("PlayerGui")
local oldGui = guiParent:FindFirstChild("RockstarExplorer")
if oldGui then
	oldGui:Destroy()
end

local gui = Instance.new("ScreenGui")
gui.Name = "RockstarExplorer"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 50

local win = box(gui, 0, 0, WIDTH, HEIGHT, PANEL, 1)
win.Name = "Window"
win.AnchorPoint = Vector2.new(1, 0.5)
win.Position = UDim2.new(1, -24, 0.5, 0)
win.Active = true
round(win, UDim.new(0, 12))
outline(win, WHITE, 0.93)
local scale = Instance.new("UIScale")
scale.Parent = win

local head = box(win, 0, 0, WIDTH, HEADER, HEAD, 4)
head.Name = "Header"
head.Active = true
round(head, UDim.new(0, 12))
box(head, 0, HEADER - 12, WIDTH, 12, HEAD, 4)
box(head, 0, HEADER - 1, WIDTH, 1, WHITE, 5).BackgroundTransparency = 0.93

local tile = box(head, 12, 9, 28, 28, BLUE, 5)
tile.BackgroundTransparency = 0.86
round(tile, UDim.new(0, 8))
do --[[ tree icon ]]
	local s = 15 / 24
	local icon = box(tile, 6.5, 6.5, 15, 15, nil, 5)
	line(icon, s, 4, 4, 13, 4, 2, BLUE_HI)
	line(icon, s, 6, 4, 6, 19, 1.6, BLUE_HI)
	line(icon, s, 6, 11.5, 10, 11.5, 1.6, BLUE_HI)
	line(icon, s, 6, 19, 10, 19, 1.6, BLUE_HI)
	line(icon, s, 13, 11.5, 20, 11.5, 2, BLUE_HI)
	line(icon, s, 13, 19, 20, 19, 2, BLUE_HI)
end
label(head, "Explorer", SEMIBOLD, 17, TITLE, 50, 0, 220, HEADER - 1)

local close = box(head, WIDTH - 38, 8, 30, 30, RED, 5, "TextButton")
close.Name = "Close"
close.Text = ""
close.AutoButtonColor = false
close.BackgroundTransparency = 1
round(close, UDim.new(0, 8))
local cross = box(close, 7.5, 7.5, 15, 15, nil, 5)
local crossLines = {
	line(cross, 15 / 24, 6, 6, 18, 18, 2, FROST),
	line(cross, 15 / 24, 18, 6, 6, 18, 2, FROST),
}

local searchBox = box(win, 12, SEARCH_Y, WIDTH - 24, 30, HEAD, 4)
round(searchBox, UDim.new(0, 8))
local searchLine = outline(searchBox, WHITE, 0.93)
local search = box(searchBox, 10, 0, WIDTH - 44, 30, nil, 5, "TextBox")
search.Name = "Search"
search.FontFace = REGULAR
search.TextSize = 15
search.TextColor3 = TEXT
search.PlaceholderText = "Search by name"
search.PlaceholderColor3 = MUTED
search.Text = ""
search.ClearTextOnFocus = false
search.ClipsDescendants = true
search.TextXAlignment = Enum.TextXAlignment.Left

local propBar = box(win, 0, PROP_BAR_Y, WIDTH, 30, HEAD, 4)
box(propBar, 0, 0, WIDTH, 1, WHITE, 5).BackgroundTransparency = 0.93
box(propBar, 0, 29, WIDTH, 1, WHITE, 5).BackgroundTransparency = 0.93
local propTitle = label(propBar, "Properties", SEMIBOLD, 15, TITLE, 14, 0, WIDTH - 28, 30)

--[[ scrolling list that only draws visible rows ]]

local function makeList(y, h, makeRow, drawRow)
	local scroll = box(win, 6, y, WIDTH - 12, h, nil, 4, "ScrollingFrame")
	scroll.ScrollBarThickness = 0
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	local rows = {}
	local list = { count = 0 }

	function list.draw()
		local first = math.max(0, math.floor(scroll.CanvasPosition.Y / ROW))
		for i, row in rows do
			local index = first + i
			local visible = index <= list.count
			row.button.Visible = visible
			row.index = if visible then index else nil
			if visible then
				row.button.Position = UDim2.fromOffset(0, (index - 1) * ROW)
				drawRow(row, index)
			end
		end
	end

	function list.setCount(count)
		list.count = count
		scroll.CanvasSize = UDim2.fromOffset(0, count * ROW)
		list.draw()
	end

	function list.top()
		scroll.CanvasPosition = Vector2.new(0, 0)
	end

	for _ = 1, math.ceil(h / ROW) + 1 do
		local button = box(scroll, 0, 0, WIDTH - 12, ROW, BLUE, 4, "TextButton")
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundTransparency = 1
		button.Visible = false
		round(button, UDim.new(0, 6))
		local row = makeRow(button)
		row.button = button
		button.MouseEnter:Connect(function()
			row.hover = true
			list.draw()
		end)
		button.MouseLeave:Connect(function()
			row.hover = false
			list.draw()
		end)
		table.insert(rows, row)
	end
	scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(list.draw)
	return list
end

--[[ class badges ]]

local KINDS = {
	{ "Script$", rgb(120, 180, 255) },
	{ "^Remote", rgb(240, 180, 70) },
	{ "^Bindable", rgb(240, 180, 70) },
	{ "Event$", rgb(240, 180, 70) },
	{ "Value$", rgb(190, 150, 255) },
	{ "Gui$", rgb(110, 215, 200) },
	{ "^UI", rgb(110, 215, 200) },
	{ "^Text", rgb(110, 215, 200) },
	{ "^Image", rgb(110, 215, 200) },
	{ "Frame$", rgb(110, 215, 200) },
	{ "Part$", rgb(150, 170, 195) },
	{ "Mesh", rgb(150, 170, 195) },
	{ "Operation$", rgb(150, 170, 195) },
	{ "^Folder$", rgb(242, 196, 106) },
	{ "^Model$", rgb(255, 150, 120) },
	{ "^Tool$", rgb(255, 150, 120) },
	{ "Player", rgb(130, 220, 140) },
	{ "^Humanoid", rgb(130, 220, 140) },
	{ "Light", rgb(255, 225, 130) },
	{ "Service$", rgb(156, 198, 255) },
	{ "Storage$", rgb(156, 198, 255) },
	{ "^Workspace$", rgb(156, 198, 255) },
}

local badges = {}
local function badgeFor(class)
	local b = badges[class]
	if not b then
		local caps = string.gsub(class, "[^%u]", "")
		b = { text = string.sub(if caps == "" then class else caps, 1, 2), color = FROST }
		for _, kind in KINDS do
			if string.find(class, kind[1]) then
				b.color = kind[2]
				break
			end
		end
		badges[class] = b
	end
	return b
end

--[[ tree data ]]
--[[ A node is { key, depth, name, class, inst? , id?, kids? , message? }. ]]
--[[ inst = something this client can see, id = something only the server can see. ]]

local LOCAL_ROOTS = {
	"Workspace", "Players", "Lighting", "MaterialService", "ReplicatedFirst", "ReplicatedStorage",
	"ServerScriptService", "ServerStorage", "StarterGui", "StarterPack", "StarterPlayer",
	"Teams", "SoundService", "TextChatService",
}
local SERVER_ONLY = if SEES_SERVER then {} else { ServerScriptService = true, ServerStorage = true }

local remote = nil
local serverRoots = {} --[[ name -> node info from the server ]]
local serverKids = {} --[[ id -> list from the server ]]
local expanded = {} --[[ key -> true ]]
local selected = nil --[[ node ]]
local nodes = {}
local treeDirty = true
local matches = nil --[[ set of instances while searching ]]

local function byName(list)
	for i, item in list do
		item.order = i
		item.sort = string.lower(item.name)
	end
	table.sort(list, function(a, b)
		if a.sort ~= b.sort then
			return a.sort < b.sort
		end
		return a.order < b.order
	end)
end

local function addMessage(depth, text)
	table.insert(nodes, { key = text .. depth, depth = depth, name = text, message = true })
end

local function addServer(info, depth)
	table.insert(nodes, { key = info.id, id = info.id, depth = depth, name = info.name, class = info.class, kids = info.kids })
	if expanded[info.id] then
		local list = serverKids[info.id]
		if not list then
			addMessage(depth + 1, "Loading...")
		else
			for _, child in list do
				addServer(child, depth + 1)
			end
		end
	end
end

local function addLocal(inst, depth)
	table.insert(nodes, { key = inst, inst = inst, depth = depth, name = inst.Name, class = inst.ClassName })
	if not (expanded[inst] or matches) then
		return
	end
	local list = {}
	for _, child in inst:GetChildren() do
		if not matches or matches[child] then
			table.insert(list, { inst = child, name = child.Name })
		end
	end
	byName(list)
	for _, item in list do
		addLocal(item.inst, depth + 1)
	end
end

local treeList
local function rebuildTree()
	treeDirty = false
	for key in expanded do
		if typeof(key) == "Instance" and not key:IsDescendantOf(game) then
			expanded[key] = nil
		end
	end
	table.clear(nodes)
	for _, name in LOCAL_ROOTS do
		local service = game:GetService(name)
		if SERVER_ONLY[name] then
			if matches then
				continue
			elseif serverRoots[name] then
				addServer(serverRoots[name], 0)
			else
				table.insert(nodes, { key = name, depth = 0, name = name, class = name, kids = true, locked = true })
				if expanded[name] then
					addMessage(1, if COMMAND_BAR then "Press Stop, then run this again" else "Add this script to ServerScriptService")
				end
			end
		elseif not matches or matches[service] then
			addLocal(service, 0)
		end
	end
	if matches and #nodes == 0 then
		addMessage(0, "No matches")
	end
	treeList.setCount(#nodes)
end

local fetching = {}
local function fetchKids(id)
	if fetching[id] or not remote then
		return
	end
	fetching[id] = true
	task.spawn(function()
		local ok, list = pcall(function()
			return remote:InvokeServer("children", id)
		end)
		fetching[id] = nil
		if ok and list then
			byName(list)
			serverKids[id] = list
		else
			serverKids[id] = nil
			expanded[id] = nil
		end
		treeDirty = true
	end)
end

--[[ properties ]]

local propRows = {} --[[ everything for the selected object ]]
local propView = {} --[[ what is on screen, with category headers ]]
local collapsed = {}
local propList

local function layoutProps()
	table.clear(propView)
	local category = nil
	for _, row in propRows do
		if row.category ~= category then
			category = row.category
			table.insert(propView, { header = category })
		end
		if not collapsed[category] then
			table.insert(propView, row)
		end
	end
	propList.setCount(#propView)
end

local function loadProps()
	local node = selected
	if not node or node.locked then
		propRows = {}
		propTitle.Text = "Properties"
		layoutProps()
		return
	end
	propTitle.Text = "Properties  -  " .. node.name
	if node.inst then
		propRows = rowsFor(node.inst)
		layoutProps()
	elseif node.id and remote then
		task.spawn(function()
			local ok, list = pcall(function()
				return remote:InvokeServer("props", node.id)
			end)
			if selected == node then --[[ ignore the answer if something else was clicked meanwhile ]]
				propRows = if ok and list then list else {}
				layoutProps()
			end
		end)
	end
end

local function select(node)
	local changed = not selected or selected.key ~= node.key
	selected = node
	if changed then
		propRows = {}
		propList.top()
		loadProps()
	end
	treeList.draw()
end

propList = makeList(PROP_Y, PROP_H, function(button)
	local row = {
		name = label(button, "", REGULAR, 14, MUTED, 10, 0, 124, ROW),
		value = label(button, "", REGULAR, 14, TEXT, 140, 0, WIDTH - 160, ROW),
		swatch = box(button, 140, 6, 12, 12, WHITE, 5),
	}
	round(row.swatch, UDim.new(0, 3))
	outline(row.swatch, WHITE, 0.8)
	button.Activated:Connect(function()
		local item = row.index and propView[row.index]
		if item and item.header then
			collapsed[item.header] = not collapsed[item.header]
			layoutProps()
		end
	end)
	return row
end, function(row, index)
	local item = propView[index]
	row.button.BackgroundTransparency = if row.hover then 0.93 else 1
	if item.header then
		row.name.FontFace = BOLD
		row.name.TextColor3 = FROST
		row.name.Text = (if collapsed[item.header] then "+  " else "-  ") .. string.gsub(item.header, "^%s+", "")
		row.name.Size = UDim2.fromOffset(WIDTH - 40, ROW)
		row.value.Text = ""
		row.swatch.Visible = false
		return
	end
	local text, color = item.text, item.color
	if item.get then
		text, color = show(item.get()) --[[ read again on every draw, so values stay live ]]
	end
	row.name.FontFace = REGULAR
	row.name.TextColor3 = MUTED
	row.name.Text = item.name
	row.name.Size = UDim2.fromOffset(124, ROW)
	row.value.Text = text
	row.value.Position = UDim2.fromOffset(if color then 160 else 140, 0)
	row.value.Size = UDim2.fromOffset(if color then WIDTH - 180 else WIDTH - 160, ROW)
	row.swatch.Visible = color ~= nil
	if color then
		row.swatch.BackgroundColor3 = color
	end
end)

--[[ tree rows ]]

local function toggle(node)
	if node.message or matches then
		return
	end
	if expanded[node.key] then
		expanded[node.key] = nil
	else
		expanded[node.key] = true
		if node.id then
			fetchKids(node.id)
		end
	end
	rebuildTree()
end

local function hasKids(node)
	if node.inst then
		return #node.inst:GetChildren() > 0
	end
	return node.kids
end

treeList = makeList(TREE_Y, TREE_H, function(button)
	local arrow = box(button, 0, 0, 20, ROW, nil, 6, "TextButton")
	arrow.Text = ""
	local chevron = box(arrow, 4, 6, 12, 12, nil, 6)
	line(chevron, 0.5, 9, 6, 15, 12, 2.6, FROST)
	line(chevron, 0.5, 15, 12, 9, 18, 2.6, FROST)
	local badge = box(button, 0, 4, 16, 16, FROST, 5)
	badge.BackgroundTransparency = 0.82
	round(badge, UDim.new(0, 4))
	local letters = label(badge, "", BOLD, 10, FROST, 0, 0, 16, 16, 6)
	letters.TextXAlignment = Enum.TextXAlignment.Center
	letters.TextTruncate = Enum.TextTruncate.None
	local row = {
		arrow = arrow,
		chevron = chevron,
		badge = badge,
		letters = letters,
		name = label(button, "", REGULAR, 15, TEXT, 0, 0, 100, ROW),
		clicked = 0,
	}
	arrow.Activated:Connect(function()
		local node = row.index and nodes[row.index]
		if node then
			toggle(node)
		end
	end)
	button.Activated:Connect(function()
		local node = row.index and nodes[row.index]
		if not node or node.message then
			return
		end
		local now = os.clock()
		local double = row.clickedKey == node.key and now - row.clicked < 0.35
		row.clicked, row.clickedKey = now, node.key
		select(node)
		if double and hasKids(node) then
			row.clicked = 0
			toggle(node)
		end
	end)
	return row
end, function(row, index)
	local node = nodes[index]
	local x = 4 + math.min(node.depth, 12) * 14
	local isSelected = selected ~= nil and selected.key == node.key
	row.button.BackgroundTransparency = if isSelected then 0.8 elseif row.hover then 0.93 else 1
	row.arrow.Position = UDim2.fromOffset(x, 0)
	row.arrow.Visible = not node.message and hasKids(node)
	row.chevron.Rotation = if expanded[node.key] or matches then 90 else 0
	row.badge.Visible = not node.message
	local textX = if node.message then x + 22 else x + 44
	if not node.message then
		local b = badgeFor(node.class)
		row.badge.Position = UDim2.fromOffset(x + 22, 4)
		row.badge.BackgroundColor3 = b.color
		row.letters.Text = b.text
		row.letters.TextColor3 = b.color
	end
	row.name.Position = UDim2.fromOffset(textX, 0)
	row.name.Size = UDim2.fromOffset(math.max(20, WIDTH - 20 - textX), ROW)
	row.name.Text = node.name
	row.name.TextColor3 = if node.message then AMBER elseif isSelected then BLUE_HI else TEXT
end)

--[[ search ]]

local searchId = 0
search:GetPropertyChangedSignal("Text"):Connect(function()
	searchId += 1
	local mine = searchId
	task.delay(0.25, function()
		if mine ~= searchId then
			return
		end
		local query = string.lower(search.Text)
		if query == "" then
			matches = nil
		else
			local found, count = {}, 0
			for _, name in LOCAL_ROOTS do
				local service = game:GetService(name)
				if not SERVER_ONLY[name] then
					for _, inst in service:GetDescendants() do
						if count < 500 and string.find(string.lower(inst.Name), query, 1, true) then
							count += 1
							local at = inst
							while at and at ~= game and not found[at] do --[[ keep its parents too ]]
								found[at] = true
								at = at.Parent
							end
						end
					end
				end
			end
			matches = found
		end
		treeList.top()
		rebuildTree()
	end)
end)
search.Focused:Connect(function()
	searchLine.Color, searchLine.Transparency = BLUE, 0.4
end)
search.FocusLost:Connect(function()
	searchLine.Color, searchLine.Transparency = WHITE, 0.93
end)

--[[ staying live ]]

local connections = {}
local alive = true

local function markDirty()
	treeDirty = true
end
for _, name in LOCAL_ROOTS do
	if not SERVER_ONLY[name] then
		local service = game:GetService(name)
		table.insert(connections, service.DescendantAdded:Connect(markDirty))
		table.insert(connections, service.DescendantRemoving:Connect(function()
			task.defer(markDirty)
		end))
	end
end

local function refreshServer()
	if not remote then
		return
	end
	local ok, roots = pcall(function()
		return remote:InvokeServer("roots")
	end)
	if ok and roots then
		for name, info in roots do
			if expanded[name] then --[[ it was open while still locked ]]
				expanded[name] = nil
				expanded[info.id] = true
			end
		end
		serverRoots = roots
		for key in expanded do
			if type(key) == "string" and not SERVER_ONLY[key] then
				fetchKids(key)
			end
		end
		treeDirty = true
	end
end

task.spawn(function()
	if SEES_SERVER then
		return
	end
	remote = ReplicatedStorage:WaitForChild(REMOTE_NAME, 15)
	while alive and remote do
		if win.Visible then
			refreshServer()
			if selected and selected.id then
				loadProps()
			end
		end
		task.wait(3)
	end
end)

task.spawn(function()
	local ticks = 0
	while alive do
		if win.Visible then
			ticks += 1
			if treeDirty or ticks % 10 == 0 then --[[ the slow pass catches renames ]]
				rebuildTree()
			end
			local inst = selected and selected.inst
			if inst and not inst:IsDescendantOf(game) then
				selected = nil
				loadProps()
				treeList.draw()
			else
				propList.draw()
			end
		end
		task.wait(0.25)
	end
end)

--[[ snow ]]

local SNOW_H = HEIGHT - HEADER
local snow = box(win, 0, HEADER, WIDTH, SNOW_H, nil, 2)
snow.ClipsDescendants = true
local rng = Random.new()
local flakes = {}
for _ = 1, math.round(WIDTH * SNOW_H / 4200) do
	local depth = rng:NextNumber()
	local r = 0.6 + depth * 2.1
	local dot = box(snow, 0, 0, r * 2, r * 2, SNOW, 2)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.BackgroundTransparency = 1 - (0.25 + depth * 0.6) * 0.3 --[[ softer than the Game tab, so text stays readable ]]
	round(dot, FULL)
	table.insert(flakes, {
		dot = dot, depth = depth, r = r, x = rng:NextNumber(0, WIDTH), y = rng:NextNumber(0, SNOW_H),
		vy = 8 + depth * 26, sway = 6 + depth * 16, phase = rng:NextNumber(0, 6.283), spin = rng:NextNumber(0.4, 1.5),
	})
end

local clock = 0
table.insert(connections, RunService.RenderStepped:Connect(function(delta)
	if not win.Visible then
		return
	end
	local dt = math.min(delta, 0.05)
	clock += dt
	local wind = math.sin(clock * 0.25) * 10 + math.sin(clock * 0.07) * 6
	for _, f in flakes do
		f.phase += f.spin * dt
		f.y += f.vy * dt
		f.x += (wind * f.depth + math.sin(f.phase) * f.sway) * dt
		if f.y > SNOW_H + 4 then
			f.x, f.y = rng:NextNumber(0, WIDTH), -4
		end
		if f.x < -6 then
			f.x = WIDTH + 6
		elseif f.x > WIDTH + 6 then
			f.x = -6
		end
		local cx = math.max(12 - f.x, f.x - (WIDTH - 12), 0)
		local cy = math.max(f.y - (SNOW_H - 12), 0)
		f.dot.Visible = cx == 0 or cy == 0 or cx * cx + cy * cy < (12 - f.r) ^ 2
		f.dot.Position = UDim2.fromOffset(f.x, f.y)
	end
end))

--[[ open, close, drag ]]

local HOVER = TweenInfo.new(0.15)
local function setHover(on)
	TweenService:Create(close, HOVER, { BackgroundTransparency = if on then 0 else 1 }):Play()
	for _, l in crossLines do
		TweenService:Create(l, HOVER, { BackgroundColor3 = if on then WHITE else FROST }):Play()
	end
end

local dragInput, dragFrom, winFrom = nil, nil, nil

local function open()
	win.Visible = true
	treeDirty = true
	scale.Scale = 0.96
	TweenService:Create(scale, TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function hide()
	dragInput = nil
	win.Visible = false
	setHover(false)
end

close.MouseEnter:Connect(function() setHover(true) end)
close.MouseLeave:Connect(function() setHover(false) end)
close.Activated:Connect(hide)

head.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragInput, dragFrom, winFrom = input, input.Position, win.Position
	end
end)
table.insert(connections, UserInputService.InputChanged:Connect(function(input)
	if not dragInput then
		return
	end
	local mouse = dragInput.UserInputType == Enum.UserInputType.MouseButton1
		and input.UserInputType == Enum.UserInputType.MouseMovement
	if mouse or input == dragInput then
		local d = input.Position - dragFrom
		win.Position = winFrom + UDim2.fromOffset(d.X, d.Y)
	end
end))
table.insert(connections, UserInputService.InputEnded:Connect(function(input)
	if dragInput and (input == dragInput or input.UserInputType == dragInput.UserInputType) then
		dragInput = nil
	end
end))
table.insert(connections, UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == TOGGLE_KEY then
		if win.Visible then
			hide()
		else
			open()
		end
	end
end))

local function closeRockstar()
	gui:Destroy()
end
_G.CloseRockstar = closeRockstar

gui.Destroying:Connect(function()
	alive = false
	if _G.CloseRockstar == closeRockstar then
		_G.CloseRockstar = nil
	end
	for _, c in connections do
		c:Disconnect()
	end
end)

expanded[workspace] = true
gui.Parent = guiParent
rebuildTree()
open()
